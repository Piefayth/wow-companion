-- Blizzard's own look for our windows (WC.Style), and every page's parts. Only
-- virtual templates are inherited, into frames of ours: the dark dialog border
-- StaticPopups use (DialogTemplates.xml), with plain art if it is missing.
local Style = {}
WC.Style = Style
-- What the parts made so far hang on, kept across this file's second run (WC.Kept): the buttons
-- the input mode lights, the charging presses and their driver, the head indicators and the bars
-- drawing them, the measuring strings. The fonts are kept by their names (each run sets them
-- again: every string holding one draws the new size and colour).
local K = WC.Kept("Style")
K.hovers, K.pressed, K.charging = K.hovers or {}, K.pressed or {}, K.charging or {}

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
		for i = shown + 1, #prompts do
			labels[i]:Hide()
			arts[i].tex:Hide()
			arts[i].text:Hide()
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
		for i = #prompts + 1, #labels do
			labels[i]:Hide()
			arts[i].tex:Hide()
			arts[i].text:Hide()
		end
		if holdIcon and not holds then holdIcon:Hide() end
		self.width = shown > 0 and x - LEGEND.between - left or 0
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
-- The vine dividers, every window's (tools/art/make_scrollbar_art.py, rule_pieces):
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
Style.VINE_CAP = 32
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
		first = capStart and piece("Left", Style.VINE_CAP, 16)
		last = capEnd and piece("Right", Style.VINE_CAP, 16)
		mid = Style.Run(owner, Style.Vine(weight .. "Mid"), false, 64)
		mid:SetHeight(16)
		made[#made + 1] = mid
		if first then first:SetPoint("LEFT") end
		if last then last:SetPoint("RIGHT") end
		mid:SetPoint("LEFT", first or owner, first and "RIGHT" or "LEFT")
		mid:SetPoint("RIGHT", last or owner, last and "LEFT" or "RIGHT")
	end
	return made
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
-- A band: every other row of a list or a table lies a shade darker, in the stone's own hue (over
-- the panel's 23,24,27 it reads 14,16,21 on screen: the player's "it's fine" on their TV,
-- 2026-12-05). Never a saturated colour: a lighter warm wash read as grey, and a dark saturated blue
-- showed as royal blue on that TV, which no screen capture sees. The rule for every list and table
-- of ours (the player, 2026-12-05: "I want the alternating rows ... maybe they need a container?
-- ... it can get boxy"): rows stand in a container with a quiet frame; rows read across, a name at
-- the left and its value at the right on one line, alternate inside it; rows that are buttons with
-- a line under their name (the Counter's doors) do not: a band there competes with the cursor's lamp.
-- Style.Band(owner) -> a texture of owner's, under its words, hidden.
Style.BAND = { 0.02, 0.031, 0.059, 0.5 }
function Style.Band(owner)
	local t = owner:CreateTexture(nil, "BACKGROUND", nil, 1)
	t:SetColorTexture(Style.BAND[1], Style.BAND[2], Style.BAND[3], Style.BAND[4])
	t:Hide()
	return t
end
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

-- Nothing spills, nothing touches (the player, 2026-12-05): every word's and every icon's ink
-- stands at least CLEAR, one spacing unit, inside its container's inner edge (a row, a slab, a
-- tab, the band, the foot, a chip, a button, a field), unless meant and said (a lit row's wash and
-- a label's vine run edge to edge; a map fills its frame). tools/test_tabs.py holds the containers
-- it can by their numbers.
Style.CLEAR = 4
-- A page (the Companion window's tabs, the settings window) is wells of stone on the window's
-- rock, standing at the page's edges, the rock showing in a SEAM between them, the thick vine down
-- it (Spine); the darker side's stone at DEEPER, as Settings' section names are. A well is flat:
-- no shadow, rim or cast (the page frame's pick, docs/looks.md 2026-12-10).
Style.SEAM, Style.DEEPER = 3, 0.8
-- A well's contents (a list's rows, a pane's lines, a map, a chart, a page's views over its wells)
-- stand PANEL_PAD in from each of its edges, whatever is past the edge: the window's gold border, a
-- divider (from a vine's frame), the room's top and its foot; never a margin left over as a
-- remainder (the player, 2026-12-10: Home's list stood further from its right edge than its left).
-- Bands that are a well's own ground run edge to edge, their words in by their own (the chat's
-- turns, Settings' sections).
Style.PANEL_PAD = 8
-- A split page's primary column share (ToolPage's list, the Chat tab's transcript beside a side panel).
Style.SPLIT = 0.55
-- The window's header band, the slate band inside its rim's top on every tab (Window.lua: a page's
-- p.host.head): HEAD_H tall; a page's header starts HEAD_PAD in from its left end, on the line a
-- list's words start on (a well's PANEL_PAD and a row's own 12; the chat's words too), its state
-- HEAD_END in from its right end, on the rows' values' edge.
Style.HEAD_H, Style.HEAD_PAD, Style.HEAD_END = 28, Style.PANEL_PAD + 12, 12
-- Service indicators at the left end of every tab's header band (Style.HeadIndicators), starting
-- at HEAD_PAD before the back chevron, title and breadcrumbs: 20 box inside HEAD_H (28) leaves
-- CLEAR (4) top and bottom; NEW_MARK is Blizzard's own notification dot.
Style.HEAD_IND_SIZE, Style.HEAD_IND_GAP, Style.HEAD_IND_PAD = 20, 6, 12
Style.NEW_MARK = "communities-icon-notification"
-- the rock under a page's wells
function Style.PageRock(page)
	local rock = page:CreateTexture(nil, "BACKGROUND", nil, -2)
	rock:SetTexture([[Interface\FrameGeneral\UI-Background-Rock]], "REPEAT", "REPEAT")
	rock:SetHorizTile(true)
	rock:SetVertTile(true)
	rock:SetAllPoints()
	return rock
end
-- A well of stone on page, shade darkening it; returns its texture, for the caller to anchor
function Style.Well(page, which, shade)
	local t = page:CreateTexture(nil, "BACKGROUND", nil, -1)
	Style.Stone(t, which, shade)
	return t
end
-- The thick vine down page's whole height, centred x from its left, in a frame of owner's (which
-- decides what it is drawn over)
function Style.Spine(owner, page, x)
	local spine = CreateFrame("Frame", nil, owner)
	spine:SetWidth(16)
	spine:SetPoint("TOP", page, "TOPLEFT", x, 0)
	spine:SetPoint("BOTTOM", page, "BOTTOMLEFT", x, 0)
	Style.VineLine(spine, "Thick", true, true, true)
	return spine
end
-- A page's vines stand over the window's shadows at the header's rule and the foot's (Window.lua's
-- shadows frame, 20 levels over its room), so a shadow falls on the stone and the rows, never
-- across the vines: set from OVER_SHADE over the page each time it shows, as a page shown in
-- another frame has its levels reset.
Style.OVER_SHADE = 25

-- The covers over a spine's ends where it meets a well's top and
-- bottom (tools/make_cover_art.py), in a frame of owner's over the spine;
-- returns it, for the caller to set its level. What else draws a stretch of
-- the spine (a section's joint) stays COVER_CUT short of its ends.
Style.COVER_CUT = 17
function Style.SpineCovers(owner, spine)
	local f = WC.ChildFrame("Frame", owner, true)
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
-- in HEAD on the dark stone, in the headings' face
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
local hovers, pressed = K.hovers, K.pressed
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
function Style.Chips(parent)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetHeight(Style.CHIP_H)
	local band = bar:CreateTexture(nil, "BACKGROUND")
	band:SetAllPoints()
	band:SetColorTexture(0, 0, 0, 0.25)
	local made = {}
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
					b:SetScript("OnClick", function(self) if self.pick then self.pick(self.key) end end)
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
	function bar:Turn(chips, chosen, dx)
		local at = 1
		for i, c in ipairs(chips) do if c.key == chosen then at = i end end
		return chips[(at - 1 + dx) % #chips + 1].key
	end
	function bar:EachText(visit)
		if not self:IsShown() then return end
		for _, b in ipairs(made) do
			if b:IsShown() then visit(b.text) end
		end
	end
	return bar
end

-- Sculpted inset view switcher shelf for the Agent side panel (Astra spec):
-- dark recessed shelf (height 29, black .51, bronze .38 hairframe, lit .11 lower lip),
-- cumulative pixel-exact segments inset 2px, lit bronze active tile (25px), idle 13px
-- bronze dividers, 12pt FRIZQT__ labels. Pages long tabs cleanly and wraps a lone oversized
-- label, returning the rendered height so the crown grows if needed.
-- Combat-safe (WC.ChildFrame only) with mouse click/hover and EachText semantic-fade support.
Style.VIEW_H = 29
function Style.ViewSwitcher(parent)
	local bar = WC.ChildFrame("Frame", parent, true)
	bar:SetHeight(Style.VIEW_H)
	local bg = Style.Unsnapped(bar:CreateTexture(nil, "BACKGROUND", nil, 2))
	bg:SetColorTexture(0, 0, 0, 0.51)
	bg:SetAllPoints()
	local frameHair = Style.Hairframe(bar, bg, { Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.38 })
	local lip = Style.Hairline(bar, "ARTWORK", 6)
	lip:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.11)
	lip:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 1, 0)
	lip:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", -1, 0)
	local probe = Style.Font(bar, Style.PanelFont(12))
	probe:SetWordWrap(false)
	probe:SetAlpha(0)
	probe:SetPoint("TOPLEFT")
	local made = {}
	bar.buttons = made

	local function makeSegment(i)
		local b = WC.ChildFrame("Button", bar, true)
		b.tile = Style.Unsnapped(b:CreateTexture(nil, "BACKGROUND", nil, 3))
		b.tile:SetColorTexture(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.26)
		b.tile:SetAllPoints()
		b.tile:Hide()
		b.tileHair = Style.Hairframe(b, b.tile, { Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.69 })
		b.tileHair:SetShown(false)
		b.wash = Style.Unsnapped(b:CreateTexture(nil, "BACKGROUND", nil, 4))
		b.wash:SetColorTexture(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.052)
		b.wash:Hide()
		b.topRule = Style.Hairline(b, "ARTWORK", 6)
		b.topRule:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.27)
		b.topRule:Hide()
		b.div = Style.Unsnapped(b:CreateTexture(nil, "ARTWORK", nil, 6))
		b.div:SetColorTexture(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.27)
		b.div:Hide()
		b.text = Style.Font(b, Style.PanelFont(12))
		b.text:SetJustifyH("CENTER")
		b.text:SetJustifyV("MIDDLE")
		b.text:SetWordWrap(false)
		b:SetScript("OnClick", function(self) if self.pick then self.pick(self.key) end end)
		Style.Hover(b)
		made[i] = b
		return b
	end

	function bar:Set(views, chosen, pick)
		local n = #views
		if n == 0 then
			for _, b in ipairs(made) do b:Hide() end
			bar:SetHeight(Style.VIEW_H)
			return Style.VIEW_H
		end
		local totalW = math.max(20, math.floor(self:GetWidth() + 0.5))
		local innerW = math.max(12, totalW - 4)
		lip:Fit()
		frameHair:SetShown(true)

		local activeIdx = 1
		local textWs, minWs = {}, {}
		local maxLabelW, sumMinW = 0, 0
		for i, v in ipairs(views) do
			if v.key == chosen then activeIdx = i end
			probe:SetWordWrap(false)
			probe:SetWidth(0)
			probe:SetText(v.name or "")
			local tw = math.ceil(probe:GetUnboundedStringWidth())
			textWs[i] = tw
			minWs[i] = tw + 10
			if tw > maxLabelW then maxLabelW = tw end
			sumMinW = sumMinW + minWs[i]
		end

		-- Decide segment layout: equal cumulative boundaries (Astra default), proportional
		-- when labels vary in length, or paged contiguous slice keeping activeIdx visible.
		local lo, hi = 1, n
		local segX, segW = {}, {}
		local barH = Style.VIEW_H
		local wrapped = false

		if maxLabelW + 8 <= math.floor(innerW / n) then
			for i = 1, n do
				local a = math.floor(innerW * (i - 1) / n)
				segX[i] = 2 + a
				segW[i] = math.floor(innerW * i / n) - a
			end
		elseif sumMinW <= innerW then
			local extra = innerW - sumMinW
			local x = 2
			for i = 1, n do
				local add = math.floor(extra * i / n) - math.floor(extra * (i - 1) / n)
				segX[i] = x
				segW[i] = minWs[i] + add
				x = x + segW[i]
			end
		else
			-- Page by measured widths so the active view always stays visible.
			lo, hi = activeIdx, activeIdx
			if minWs[activeIdx] > innerW then
				wrapped = true
				probe:SetWordWrap(true)
				probe:SetWidth(math.max(12, innerW - 8))
				probe:SetText(views[activeIdx].name or "")
				barH = math.max(Style.VIEW_H, math.ceil(probe:GetStringHeight()) + 16)
				segX[activeIdx] = 2
				segW[activeIdx] = innerW
			else
				local used = minWs[activeIdx]
				while true do
					local grew = false
					if hi < n and used + minWs[hi + 1] <= innerW then
						hi = hi + 1
						used = used + minWs[hi]
						grew = true
					end
					if lo > 1 and used + minWs[lo - 1] <= innerW then
						lo = lo - 1
						used = used + minWs[lo]
						grew = true
					end
					if not grew then break end
				end
				local count = hi - lo + 1
				local extra = innerW - used
				local x = 2
				for i = lo, hi do
					local k = i - lo + 1
					local add = math.floor(extra * k / count) - math.floor(extra * (k - 1) / count)
					segX[i] = x
					segW[i] = minWs[i] + add
					x = x + segW[i]
				end
			end
		end

		local tileH = barH - 4
		local hairW = Style.Snap(bar, Style.HAIR)
		local titleInk, muteInk = Style.PANEL_INK.title, Style.PANEL_INK.mute

		for i = 1, math.max(n, #made) do
			local b = made[i]
			local v = views[i]
			if v and i >= lo and i <= hi then
				b = b or makeSegment(i)
				local on = (i == activeIdx)
				local tx, tw = segX[i], segW[i]
				b.key, b.pick, b.active = v.key, pick, on
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", bar, "TOPLEFT", tx, -2)
				b:SetSize(tw, tileH)

				b.tile:SetShown(on)
				b.tileHair:SetShown(on)
				if on then
					b.wash:ClearAllPoints()
					b.wash:SetPoint("TOPLEFT", b, "TOPLEFT", 1, -1)
					b.wash:SetSize(math.max(1, tw - 2), math.min(11, math.max(1, tileH - 2)))
					b.wash:Show()
					b.topRule:ClearAllPoints()
					b.topRule:SetPoint("TOPLEFT", b, "TOPLEFT", 1, -1)
					b.topRule:SetWidth(math.max(1, tw - 2))
					b.topRule:Fit()
					b.topRule:Show()
					b.div:Hide()
				else
					b.wash:Hide()
					b.topRule:Hide()
					local showDiv = (i > lo) and (i - 1 ~= activeIdx)
					b.div:SetShown(showDiv)
					if showDiv then
						b.div:ClearAllPoints()
						b.div:SetPoint("LEFT", b, "LEFT", 0, 0)
						b.div:SetSize(hairW, 13)
					end
				end

				b.text:ClearAllPoints()
				b.text:SetFontObject(Style.PanelFont(12))
				b.text:SetWordWrap(wrapped)
				b.text:SetMaxLines(wrapped and 0 or 1)
				b.text:SetWidth(math.max(1, tw - 8))
				b.text:SetPoint("CENTER", b, "CENTER", 0, 0)
				b.text:SetText(v.name or "")
				local c = on and titleInk or muteInk
				b.text:SetTextColor(c[1], c[2], c[3], 1)
				b:Show()
			elseif b then
				b.active = false
				b:Hide()
			end
		end

		bar:SetHeight(barH)
		return barH
	end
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
	return bar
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
-- One physical pixel in region's units (the screen 768 units high at scale 1): for what stands on
-- the screen's own pixels (a screenshot's crop, a position put on the grid); a look's size is
-- Style.Snap's.
function Style.Pixel(region)
	local high = GetPhysicalScreenSize and select(2, GetPhysicalScreenSize()) or 768
	return 768 / high / (region.GetEffectiveScale and region:GetEffectiveScale() or 1)
end
-- A look's size, given in UI units so it scales with the window as every other size does, drawn as
-- a whole number of physical pixels, at least one: crisp at any resolution and UI scale, its
-- proportion kept (the player, 2026-12-08: "it should work for ARBITRARY RESOLUTION"; counted in
-- physical pixels, the lit row's lines stood twice as thick in proportion at 1920x1080 as at
-- 3840x2160). The looks were approved at 3840x2160 at the player's scale, about 2 pixels a unit
-- there (a two-line row 94 px, 47 at 1920x1080), so a size approved as n pixels is n/2 units.
-- Style.Snap(region, units) -> the size in region's units.
function Style.Snap(region, units)
	local px = Style.Pixel(region)
	return math.max(1, math.floor(units / px + 0.5)) * px
end
-- the thinnest line, a hairline's: one pixel at 3840x2160 and anything smaller, more only past it
Style.HAIR = 0.5
-- A hairline of owner's to anchor across something (a row's divider, a table's rule): never
-- snapped, as the frame's lines below and for their reason (snapped, the divider under the Counter's
-- first door was not drawn at all: the player's photo, and counted on a capture, 2026-12-06), its
-- width Style.HAIR at the scale it is shown at: line:Fit() where it is laid. Style.Hairline(owner,
-- layer, sub)
function Style.Hairline(owner, layer, sub)
	local line = Style.Unsnapped(owner:CreateTexture(nil, layer or "BACKGROUND", nil, sub))
	line:SetColorTexture(1, 1, 1, 1)
	function line:Fit() self:SetHeight(Style.Snap(owner, Style.HAIR)) end
	line:Fit()
	return line
end
-- A hairline frame round anchor, drawn by owner: Style.Hairframe(owner, anchor, colour, outside, weight) ->
-- its four lines (outside: round anchor, else inside its edges); hair:Colour(r, g, b, a),
-- hair:SetShown(on). Its lines are weight hairlines wide at the scale they are shown at (measured again
-- at every showing) and are never snapped to the pixel grid. Measured on the engine
-- (tools/hairlines.py, 2026-12-06: 24 containers and 24 small frames at fractional steps, inside a scroll frame at the window's
-- scale, counted on a full-resolution capture): unsnapped, 192 lines of 192 are one full-strength
-- pixel; snapped, 4 are not drawn at all and 8 are two pixels. The game rounds a snapped line's two
-- edges on their own around a threshold, so a line whose edge falls near it comes out none or two
-- (a container's foot missing under Collect, a top on Errands). An unsnapped one-pixel line is
-- not soft: the game fills exactly the one row or column its middle falls in.
local HAIR_SIDES = { { "TOPLEFT", "TOPRIGHT", -1, 1, 1, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", -1, -1, 1, -1 },
	{ "TOPLEFT", "BOTTOMLEFT", -1, 1, -1, -1 }, { "TOPRIGHT", "BOTTOMRIGHT", 1, 1, 1, -1 } }
function Style.Hairframe(owner, anchor, colour, outside, weight)
	local hair = {}
	for i = 1, 4 do
		hair[i] = Style.Unsnapped(owner:CreateTexture(nil, "OVERLAY"))
		hair[i]:SetColorTexture(1, 1, 1, 1)
	end
	-- laid again only when its snapped width changes (a scale or resolution change): a show at every
	-- draw re-anchoring four lines was most of Sell's draw (2.2 ms to 6.6, 11 on the release's machine)
	local laid
	local function fit()
		local w = Style.Snap(owner, Style.HAIR) * (weight or 1)
		if w == laid then return end
		laid = w
		local out = outside and w or 0
		for i, side in ipairs(HAIR_SIDES) do
			local t = hair[i]
			t:ClearAllPoints()
			t:SetPoint(side[1], anchor, side[1], side[3] * out, side[4] * out)
			t:SetPoint(side[2], anchor, side[2], side[5] * out, side[6] * out)
			if i <= 2 then t:SetHeight(w) else t:SetWidth(w) end
		end
	end
	fit()
	function hair:Colour(r, g, b, a)
		for i = 1, 4 do self[i]:SetVertexColor(r, g, b, a or 1) end
	end
	function hair:SetShown(on)
		if on then fit() end
		for i = 1, 4 do self[i]:SetShown(on and true or false) end
	end
	function hair:SetAlpha(a)
		for i = 1, 4 do self[i]:SetAlpha(a) end
	end
	hair:Colour(colour[1], colour[2], colour[3], colour[4])
	return hair
end
-- The chosen thing is lit, never painted (the player, 2026-12-05, from the art director's mocks: "a
-- lamp held to a row"): two lines and a wash between them, in our lit bronze, falling from the
-- row's middle to nothing at its ends. Our own art (tools/make_lamp_art.py; the player, 2026-12-06,
-- of round 3 beside the game's: "new highlight looks good, keep it"): it was Blizzard's
-- Options_List_Active laid over the row, 21 pixels stretched to a two-line row's 96, its lines five
-- soft pixels ("a little stretched"). Four bands of one texture, never snapped: the top line, the
-- wash stretched between the lines, the foot line, and the wash under it. The two lines stand on the
-- row's own edges, where the rows' dividers are, the wash under the foot line hanging below the row
-- (the foot line lifted off the row's foot by it stood above the divider every lamp of every list,
-- "slightly misaligned vertically compared to the thin row-dividing border", the player, 2026-12-09).
-- The lines and the lift are the art's texels as the player approved them at 3840x2160, a pixel each
-- (4 and 5), taken as sizes of the look (Style.Snap: 2 and 2.5 units, whole pixels at every
-- showing), so the lamp keeps its proportion at any resolution: counted in physical pixels they
-- stood twice as thick at 1920x1080 ("the small row highlight is too thick"). Style.Lamp(owner, sub,
-- layer) -> the lamp, laid over owner (in its BACKGROUND, or layer: the faint hover's HIGHLIGHT),
-- hidden: lamp:SetShown(on), Show, Hide, IsShown, SetAlpha(a), SetVertexColor(r, g, b), Wash(on).
local LAMP = { art = ART .. "Lamp-3", high = 128, line = 4, footIn = 5, alpha = 0.92 } -- make_lamp_art.py's height, LINE, FOOT_IN
-- the lamp's line and the wash under its foot line on owner, in owner's units
local function lampLines(owner)
	return Style.Snap(owner, LAMP.line / 2), Style.Snap(owner, LAMP.footIn / 2)
end
function Style.Lamp(owner, sub, layer)
	local lamp, bands = { shown = false }, {}
	local foot = LAMP.high - LAMP.footIn
	for i, v in ipairs({ { 0, LAMP.line }, { LAMP.line, foot - LAMP.line }, { foot - LAMP.line, foot }, { foot, LAMP.high } }) do
		local t = Style.Unsnapped(owner:CreateTexture(nil, layer or "BACKGROUND", nil, sub or 5))
		t:SetTexture(LAMP.art)
		t:SetTexCoord(0, 1, v[1] / LAMP.high, v[2] / LAMP.high)
		t:SetBlendMode("ADD")
		t:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], LAMP.alpha)
		t:Hide()
		bands[i] = t
	end
	bands[1]:SetPoint("TOPLEFT")
	bands[1]:SetPoint("TOPRIGHT")
	bands[2]:SetPoint("TOPLEFT", bands[1], "BOTTOMLEFT")
	bands[2]:SetPoint("BOTTOMRIGHT", bands[3], "TOPRIGHT")
	bands[3]:SetPoint("BOTTOMLEFT")
	bands[3]:SetPoint("BOTTOMRIGHT")
	bands[4]:SetPoint("TOPLEFT", bands[3], "BOTTOMLEFT")
	bands[4]:SetPoint("TOPRIGHT", bands[3], "BOTTOMRIGHT")
	local r, g, b, a = Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 1
	-- the bands as they stand at the scale shown: whole, or (plain) its two lines alone
	local function fit()
		local line, lift = lampLines(owner)
		bands[1]:SetHeight(line)
		bands[3]:SetHeight(line)
		bands[4]:SetHeight(lift)
		for i, t in ipairs(bands) do t:SetShown(lamp.shown and not (lamp.plain and (i == 2 or i == 4))) end
	end
	function lamp:SetShown(on)
		self.shown = on and true or false
		fit()
	end
	-- its wash, or its two lines alone (a row held its time is one even tone from end to end: the
	-- lamp's wash over it, strongest at the row's middle, made its ends read as fading and stood as
	-- a brighter strip beside each line: on a capture)
	function lamp:Wash(on)
		if self.plain == not on then return end
		self.plain = not on
		fit()
	end
	function lamp:Show() self:SetShown(true) end
	function lamp:Hide() self:SetShown(false) end
	function lamp:IsShown() return self.shown end
	function lamp:SetAlpha(alpha)
		a = alpha
		for _, t in ipairs(bands) do t:SetVertexColor(r, g, b, LAMP.alpha * a) end
	end
	function lamp:SetVertexColor(red, green, blue)
		r, g, b = red, green, blue
		self:SetAlpha(a)
	end
	lamp.bands = bands
	return lamp
end
-- A square button of ours under the cursor holds Ember (tools/make_glow_art.py; the player, 2026-12-05:
-- a row's lamp on a tile cut through its words, a lit hairline was "sooo subtle"; "a glow would be
-- good if it wasn't shit"; this one "good" at EMBER, the glow alone marking it, its name as at
-- rest): one additive nine-slice, the button's own frame heating, a glow inside it that drops fast
-- and tails long, a small bloom outside, lit from above; its face a breath warmer. Additive is the
-- glow: laid over with a normal blend it was a yellow paint, at any strength or tint (the player,
-- 2026-12-05). Its colour is the lamp's, the lit bronze (one highlight: its own amber read as another
-- colour beside the rows', the player, 2026-12-09).
-- Style.Ember(owner) -> ember, drawn by owner (hidden); ember:SetShown(on).
local EMBER = 0.45          -- its strength (the art at 1 was "a little too strong")
local EMBER_ART = { corner = 28, out = 6, cut = 56 / 144 } -- the texture's own (make_glow_art.py: CORNER, BLOOM, its corner's share)
function Style.Ember(owner)
	local ember = {}
	local c, o, k = EMBER_ART.corner, EMBER_ART.out, EMBER_ART.cut
	local xs = { { "LEFT", -o }, { "LEFT", c - o }, { "RIGHT", o - c }, { "RIGHT", o } }
	local ys = { { "TOP", o }, { "TOP", o - c }, { "BOTTOM", c - o }, { "BOTTOM", -o } }
	local cut = { 0, k, 1 - k, 1 }
	for i = 1, 3 do
		for j = 1, 3 do
			local t = Style.Unsnapped(owner:CreateTexture(nil, "BORDER", nil, 7))
			t:SetTexture(ART .. "Ember-3", "CLAMP", "CLAMP")
			t:SetTexCoord(cut[j], cut[j + 1], cut[i], cut[i + 1])
			t:SetBlendMode("ADD")
			t:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], EMBER)
			t:SetPoint("TOPLEFT", owner, ys[i][1] .. xs[j][1], xs[j][2], ys[i][2])
			t:SetPoint("BOTTOMRIGHT", owner, ys[i + 1][1] .. xs[j + 1][1], xs[j + 1][2], ys[i + 1][2])
			ember[#ember + 1] = t
		end
	end
	local face = owner:CreateTexture(nil, "BACKGROUND", nil, 2)
	face:SetColorTexture(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.045 * EMBER)
	face:SetBlendMode("ADD")
	face:SetAllPoints()
	ember[#ember + 1] = face
	function ember:SetShown(on)
		for _, t in ipairs(self) do t:SetShown(on and true or false) end
	end
	ember:SetShown(false)
	return ember
end
-- A run of rows sits in a container: sunk a little into the page's stone (a shade darker, as the
-- mock the player approved measures: 18 against the column's 21) in a one-pixel bronze frame. Style.Container(owner) -> box, drawn by owner under its children;
-- box:Set(x, top, w, h) from owner's top left, box:Hide().
local CONTAINER_LINE = 0.3 -- quiet: at 0.55 a list read as a box drawn round its rows ("a little boxy with its border")
Style.CONTAINER_LINE = CONTAINER_LINE -- for what is a container of one (a tile)
function Style.Container(owner)
	local box = {}
	box.stone = owner:CreateTexture(nil, "BACKGROUND", nil, 1)
	box.stone:SetColorTexture(0, 0, 0, 0.13)
	box.hair = Style.Hairframe(owner, box.stone, { Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], CONTAINER_LINE })
	function box:Set(x, top, w, h)
		self.stone:ClearAllPoints()
		self.stone:SetPoint("TOPLEFT", owner, "TOPLEFT", x, top)
		self.stone:SetSize(w, h)
		self.stone:Show()
		self.hair:SetShown(true)
	end
	function box:Hide()
		self.stone:Hide()
		self.hair:SetShown(false)
	end
	return box
end
-- Lead stage enclosure (Astra spec): dark Slate ("you") with bronze .49 hairframe,
-- lit top hairline .32 at +1, 2px top highlight .036, black lower lip .72, and pooled
-- internal bronze .30 hairline dividers between adjacent members. Drawn as textures on
-- owner so child frames sit cleanly above it and combat never creates parented frames.
-- Parks hidden textures at (0,0) 1x1 so retired stages never overhang scroll bounds.
function Style.Stage(owner)
	local stage = { dividers = {} }
	local stone = owner:CreateTexture(nil, "BACKGROUND", nil, 0)
	Style.Stone(stone, "you")
	stone:Hide()
	stage.stone = stone
	local hair = Style.Hairframe(owner, stone, { Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.49 })
	hair:SetShown(false)
	stage.hair = hair
	local topLine = Style.Hairline(owner, "ARTWORK", 6)
	topLine:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.32)
	topLine:Hide()
	stage.topLine = topLine
	local topGlow = Style.Unsnapped(owner:CreateTexture(nil, "BACKGROUND", nil, 1))
	topGlow:SetColorTexture(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.036)
	topGlow:Hide()
	stage.topGlow = topGlow
	local botLip = Style.Unsnapped(owner:CreateTexture(nil, "ARTWORK", nil, 6))
	botLip:SetColorTexture(0, 0, 0, 0.72)
	botLip:Hide()
	stage.botLip = botLip

	local function park(t)
		t:Hide()
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, 0)
		t:SetSize(1, 1)
	end

	function stage:Set(x, top, w, h, dividers)
		w = math.max(4, w)
		h = math.max(4, h)
		stone:ClearAllPoints()
		stone:SetPoint("TOPLEFT", owner, "TOPLEFT", x, top)
		stone:SetSize(w, h)
		stone:Show()
		hair:SetShown(true)

		topLine:ClearAllPoints()
		topLine:SetPoint("TOPLEFT", owner, "TOPLEFT", x + 1, top - 1)
		topLine:SetWidth(w - 2)
		topLine:Fit()
		topLine:Show()

		topGlow:ClearAllPoints()
		topGlow:SetPoint("TOPLEFT", owner, "TOPLEFT", x + 1, top - 2)
		topGlow:SetSize(w - 2, 2)
		topGlow:Show()

		botLip:ClearAllPoints()
		botLip:SetPoint("TOPLEFT", owner, "TOPLEFT", x + 1, top - h + 2)
		botLip:SetSize(w - 2, 1)
		botLip:Show()

		local count = dividers and #dividers or 0
		for i = 1, count do
			local d = self.dividers[i]
			if not d then
				d = Style.Hairline(owner, "ARTWORK", 6)
				d:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.30)
				self.dividers[i] = d
			end
			d:ClearAllPoints()
			d:SetPoint("TOPLEFT", owner, "TOPLEFT", x + 1, top - dividers[i])
			d:SetWidth(w - 2)
			d:Fit()
			d:Show()
		end
		for i = count + 1, #self.dividers do park(self.dividers[i]) end
		self.shown = true
	end

	function stage:Hide()
		park(stone)
		hair:SetShown(false)
		park(topLine)
		park(topGlow)
		park(botLip)
		for _, d in ipairs(self.dividers) do park(d) end
		self.shown = false
	end

	function stage:IsShown() return self.shown == true end

	return stage
end
-- Item cards use the actual link and both tooltip colours. Keep the model in game
-- order for text reads; the card groups requirements with the unit price below
-- the set. Every value from the game passes shown before inspection.
Style.TIP_LINE = 20
local TIP_ICON, TIP_GAP = 36, 10
local MISSING = { .6, .6, .6 }
local TIP_SKIP = { SellPrice = true, Blank = true, Separator = true } -- lines that are no words of the item's own
local secret = issecretvalue or function() return false end
-- v itself when the game shows it: asked whether it is secret before anything else is done with it,
-- a comparison with nil too (nil is no secret, and comes back as itself)
local function shown(v)
	if secret(v) then return nil end
	return v
end
local function tipText(v)
	v = shown(v)
	return type(v) == "string" and v ~= "" and v or nil
end
local function tipColour(c)
	c = shown(c)
	if type(c) ~= "table" then return nil end
	local r, g, b = shown(c.r), shown(c.g), shown(c.b)
	return type(r) == "number" and type(g) == "number" and type(b) == "number" and { r, g, b } or nil
end
-- the game's own red (RED_FONT_COLOR: what a tooltip writes an unmet requirement in), the same
-- numbers exactly (measured 2026-12-06 on a pattern's "Requires Level 56" and "Requires Tailoring
-- (260)": 1, 0.12549020349979401, 0.12549020349979401 in the line and in the constant)
local function isRed(c)
	local red = RED_FONT_COLOR
	return c ~= nil and red ~= nil and c[1] == red.r and c[2] == red.g and c[3] == red.b
end
-- Keep the tooltip's strings intact for reads. Only assign layout roles where the
-- client supplies a line type or an exact text form. Unrecognised lines stay verbatim.
local function itemRoles(lines)
	local worn
	for i,l in ipairs(lines) do
		if i > 1 and not l.right and not l.piece then
			local s = l.left
			local have, count = s:match("^.+ %((%d+)/(%d+)%)$")
			if have and tonumber(count) > 0 and tonumber(count) <= #lines-i then
				local n = tonumber(count)
				for j=i+1,i+n do
					if lines[j].right or not lines[j].left:match("^  %S") then n=0 break end
				end
				if n > 0 then
					worn, l.set = tonumber(have), n
					for j=i+1,i+n do
						local piece = lines[j]
						piece.piece = piece.left:sub(3)
						if worn == 0 then piece.colour = MISSING end
					end
				end
			end
			l.binding = l.role == "ItemBinding" or s == "Binds when picked up" or s == "Binds when equipped"
			l.requirement = l.role == "UsageRequirement" or s:match("^Requires Level %d+$") ~= nil
			local label, body = s:match("^(%(%d+%) Set:) (.+)$")
			if label then
				l.bonus = tonumber(label:match("%d+"))
				l.inactive = worn and l.bonus > worn
			else
				label, body = s:match("^([^:]+:) (.+)$")
				if label ~= "Equip:" and label ~= "Use:" and label ~= "Chance on hit:" then label=nil end
			end
			if label then l.effect, l.body = label, body end
		end
	end
end

function Style.ItemTip(link)
	local lines = {}
	local ok, name, _, _, level, _, _, kind, _, slot, icon, sell = pcall(C_Item.GetItemInfo, link)
	-- none given yet (nil, and no secret): asked for; a name the game hides is no item still to come
	local absent = ok and not secret(name) and name == nil
	name = ok and tipText(name)
	if not name then
		if absent then WC.ItemAsk(link) end
		return lines
	end
	-- the head: the name the game gave for the item, whatever of its tooltip it shows
	link = shown(link)
	lines.item = type(link) == "number" and link or tonumber(type(link) == "string" and link:match("item:(%d+)") or nil)
	lines[1] = { left = name }
	local kinds = {}
	for name, v in pairs(Enum and Enum.TooltipDataLineType or {}) do kinds[v] = name end
	-- what the head's small line says in place of a tooltip line: the item's slot and kind as the
	-- game names them, and its own word for a reagent; a line that says exactly one of these (each
	-- side of it) is the head's, never a guess at what a line means
	slot, kind = tipText(slot), tipText(kind)
	local heads = {}
	for _, word in ipairs({ slot and tipText(_G[slot]) or false, kind or false, tipText(PROFESSIONS_USED_IN_COOKING) or false }) do
		if word then heads[word] = true end
	end
	local said = {}
	-- its vendor price left out of the tooltip: the block's own last line says it
	local got, data = pcall(C_TooltipInfo.GetHyperlink, link, nil, nil, true)
	data = got and shown(data)
	local list = type(data) == "table" and shown(data.lines)
	lines.instance = list and shown(data.dataInstanceID) or nil
	for i, line in ipairs(type(list) == "table" and list or {}) do
		line = shown(line)
		local left = type(line) == "table" and tipText(line.leftText)
		local what = left and shown(line.type)
		if i == 1 then
			-- the tooltip's first line is the item's name: the head takes its colour (the line hidden,
			-- the next is never taken for the name)
			lines[1].colour = type(line) == "table" and tipColour(line.leftColor) or nil
		elseif left and not (what and TIP_SKIP[kinds[what]]) then
			local right = tipText(line.rightText)
			if heads[left] and (right == nil or heads[right]) then
				said[#said + 1] = left
				said[#said + 1] = right
			else
				local colour = tipColour(line.leftColor)
				lines[#lines + 1] = { left = left, right = right, role = kinds[what],
					colour = colour, rightColour = tipColour(line.rightColor), red = isRed(colour) or nil }
			end
		end
	end
	level, sell, icon = shown(level), shown(sell), shown(icon)
	if type(level) == "number" and level > 0 then table.insert(said, 1, ("Item Level %d"):format(level)) end
	lines.kind = #said > 0 and table.concat(said, "   ") or nil
	lines.icon = (type(icon) == "number" or type(icon) == "string") and icon or nil
	local coins = type(sell) == "number" and sell > 0 and Style.Money(sell, true)
	if coins then lines[#lines + 1] = { left = "Vendors for", right = coins, price = true } end
	itemRoles(lines)
	return lines
end
-- Measure on the card at its final scale. A preflight for a scrolling list
-- uses a single font string on that list, never the root UI's font metrics.
local probes = setmetatable({}, { __mode = "k" })
local WHITE, BONUS, THRESHOLD = {1,1,1}, {.74,.74,.74}, {.87,.87,.87}
local function formatTip(fs, face, text, width, spacing)
	fs:SetFontObject(face)
	fs:SetSpacing(spacing)
	fs:SetWordWrap(width ~= nil)
	fs:SetWidth(width or 0)
	fs:SetText(text)
end
local function balance(fs, width)
	local high = fs:GetStringHeight()
	fs:SetWidth(0)
	local lo, hi = 1, width
	if fs:GetStringHeight() ~= high then
		while lo < hi do
			local mid = math.floor((lo + hi) / 2)
			fs:SetWidth(mid)
			if fs:GetStringHeight() == high then hi = mid else lo = mid + 1 end
		end
	end
	fs:SetWidth(hi)
end
local function layout(lines, w, owner, block)
	if #lines == 0 then return 0, 0 end
	local probe = probes[owner]
	if not probe then
		probe = Style.Font(owner, Style.FONT.row)
		probe:Hide()
		probes[owner] = probe
	end
	local a, b, least = 0, 0, nil
	local item = lines.item
	local pad = item and 14 or 0
	local width = math.max(1, math.floor(w - 2 * pad))
	local row, spacing = Style.FONT.row, item and 2 or 0
	local ink = item and WHITE or Style.PARCHMENT
	local function length(text)
		formatTip(probe, row, text, nil, spacing)
		return math.ceil(probe:GetStringWidth())
	end
	local function place(fs, x, y)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", pad+x, -y)
	end
	local function add(text, x, y, wide, colour, right, face, wrap)
		face = face or row
		local fs = probe
		if block then
			if right then b=b+1 else a=a+1 end
			local pool, index = right and block.right or block.left, right and b or a
			fs = pool[index] or Style.Font(owner, face)
			pool[index] = fs
			place(fs, x, y)
		end
		formatTip(fs, face, text, wide, face == row and spacing or 0)
		fs:SetJustifyH(right and "RIGHT" or "LEFT")
		if block then
			fs:SetTextColor(unpack(colour or ink))
			fs:Show()
		end
		if wrap then balance(fs, wide) end
		return math.ceil(fs:GetStringHeight())
	end
	local from = TIP_ICON + TIP_GAP
	local wide = math.max(1, width - from)
	local top = item and 12 or 0
	local title = add(lines[1].left, from, top, wide, lines[1].colour, false, lines.compact and row or Style.FONT.title)
	local head = title
	if lines.kind then head = title + 2 + add(lines.kind, from, top+title+2, wide, Style.BRONZE, false, Style.FONT.caption) end
	if block then
		local rise = top + math.max(0, (TIP_ICON - head) / 2)
		place(block.left[1], from, rise)
		if lines.kind then place(block.left[2], from, rise+title+2) end
		block.icon:ClearAllPoints()
		block.icon:SetPoint("CENTER", owner, "TOPLEFT", pad+TIP_ICON/2, -top-TIP_ICON/2)
	end
	local y = top + math.max(TIP_ICON, head)
	local function pair(l)
		local rw = length(l.right)
		if length(l.left) + rw + 10 <= width then
			return math.max(add(l.left, 0, y, width-rw-10, l.colour or Style.LABEL),
				add(l.right, width-rw, y, rw, l.rightColour, true))
		end
		local h = add(l.left, 0, y, width, l.colour)
		return h + 2 + add(l.right, 0, y+h+2, width, l.rightColour, true)
	end
	local function effect(label, body, colour, badge)
		local offset = length(label) + 6
		if offset >= width or length(body:match("^%S+") or "") > width-offset then
			return add(label.." "..body, 0, y, width, colour, false, row, true)
		end
		return math.max(add(label, 0, y, offset, badge or colour),
			add(body, offset, y, width-offset, colour, false, row, true))
	end
	local function pieces(start, count)
		local col = math.floor((width-10)/2)
		for j=start,start+count-1 do
			if length(lines[j].piece) > col then col = width break end
		end
		local split = col == width and count or math.ceil(count/2)
		local left, right = y, y
		for j=start,start+count-1 do
			local l = lines[j]
			if j-start < split then left = left + add(l.piece, 0, left, col, l.colour) + 2
			else right = right + add(l.piece, col+10, right, col, l.colour) + 2 end
		end
		return math.max(left,right)-2
	end
	local requirements, price = {}, nil
	local i, gap = 2, 10
	while i <= #lines do
		local l = lines[i]
		if l.price then price = "Sell Price  " .. l.right
		elseif l.requirement then requirements[#requirements+1] = l
		else
			y = y + math.max(gap, l.set and 14 or l.effect and 8 or 0)
			gap = item and 2 or 4
			if l.set then
				y = y + add(l.left, 0, y, width, l.colour) + 4
				y = pieces(i+1, l.set)
				gap = 12
				i = i + l.set
			elseif l.effect then
				local c = l.inactive and BONUS or l.colour
				y = y + effect(l.effect, l.body, c, l.inactive and THRESHOLD or c)
				gap = 8
			elseif l.right then y = y + pair(l)
			else
				y = y + add(l.left, 0, y, width, l.colour)
				if l.binding then gap = 6 end
			end
		end
		if i >= 3 and not least then least = y end
		i = i + 1
	end
	if price or #requirements > 0 then
		if block then
			local rule = owner.rule
			rule:ClearAllPoints()
			rule:SetPoint("TOPLEFT", 10, -y-8)
			rule:SetWidth(math.max(1, w-20))
			rule:Show()
		end
		y = y + 28
		local pw = price and length(price)
		local first = requirements[1]
		local beside = first and pw and length(first.left) + 16 + pw <= width
		for j,l in ipairs(requirements) do
			if j > 1 then y = y + 2 end
			local h = add(l.left, 0, y, j == 1 and beside and width-pw-16 or width, l.colour)
			if j == 1 and beside then h = math.max(h, add(price, width-pw, y, pw, WHITE, true)) end
			y = y + h
		end
		if price and not beside then
			if first then y = y + 6 end
			y = y + add(price, 0, y, width, WHITE, true)
		end
	end
	local high = y + (item and 12 or 0)
	return high, least or high
end
function Style.TipHeight(lines, w, owner)
	return layout(lines, w, owner or UIParent)
end
function Style.TipBlock(owner)
	local block = { left = {}, right = {} }
	local function hide(fs) fs:Hide() end
	local function card()
		local box = WC.ChildFrame("Frame", owner, true)
		local stone = box:CreateTexture(nil, "BACKGROUND")
		-- One unbroken piece of slate, including on tall sets. Only the text groups change.
		stone:SetTexture(Style.STONE.you, "CLAMP", "CLAMP")
		stone:SetVertexColor(.86, .93, 1)
		stone:SetAllPoints()
		box.stone = stone
		local c = Style.BRONZE
		box.hair = Style.Hairframe(box, stone, {c[1],c[2],c[3],CONTAINER_LINE}, false, 2)
		box.rule = WC.ChildFrame("Frame", box, true)
		box.rule:SetHeight(16)
		Style.VineLine(box.rule, "", false, true, true)
		return box
	end
	function block:Set(lines, x, top, w, room)
		self:Hide()
		if #lines == 0 then return 0 end
		local box = self.box or card()
		self.box = box
		self.icon = self.icon or box:CreateTexture(nil, "ARTWORK")
		local scale, high, limit = 1, nil, room
		-- A fixed preview can change font metrics when scaled. Refit only if the
		-- measured height grows; each pass must strictly increase the line budget.
		repeat
			box:SetScale(scale)
			box:ClearAllPoints()
			box:SetPoint("TOPLEFT", owner, "TOPLEFT", (x + w*(1-scale)/2)/scale, top/scale)
			box:SetWidth(w)
			box.rule:Hide()
			high = layout(lines, w, box, self)
			if not limit or high <= limit then break end
			limit, scale = high, room/high
			self:EachText(hide)
		until false
		box:SetHeight(high)
		self.item = lines.item
		WC.TrackItemTip(box, lines)
		box.hair:SetShown(lines.item)
		box.stone:SetShown(not not lines.item)
		Style.Icon(box, self.icon, lines.icon, false, TIP_ICON)
		box:Show()
		return high * scale
	end
	function block:EachText(visit)
		for _,fs in ipairs(self.left) do visit(fs) end
		for _,fs in ipairs(self.right) do visit(fs) end
	end
	function block:Hide()
		self:EachText(hide)
		self.item = nil
		if self.box then WC.TrackItemTip(self.box, nil) self.box:Hide() end
	end
	return block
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
-- Every icon of ours (the player, 2026-12-05: the game's icon files carry a grey bevel of their
-- own, "the ugly default icon border"): Style.Icon(owner, tex, icon, atlas, box) sets tex, a
-- texture of owner's anchored by its CENTER, to icon in a box `box` square: an icon file cropped
-- of its bevel, at a row's size in one clean pixel line of dim bronze (the bark rim read busy
-- there), from ICON_RIMMED up inside the bark rim; line and rim inside the box (so what held a
-- box-sized icon clear of its container holds them clear); a glyph (an atlas, or a file that is no icon art:
-- a mailbox, a quest's mark) as it is, the box whole; nil hides it. Style.IconAlpha(tex, a) fades
-- both. Style.IconKind(icon, atlas) -> "art" (an item's or a spell's picture: a file ID, or a file
-- of Interface\Icons), "glyph", or nil. A row's icon is its own thing's: a list holding items and
-- quests shows each its own kind's, in the order given.
local ICON_CROP, ICON_RIM, ICON_RIMMED = 0.07, 2, 32
local ICON_LINE = { 0.42, 0.31, 0.18, 1 }
-- a quest's marks wherever a quest is drawn (the Compendium's rows, a panel's rows and plan), the game's
-- own atlases, glyphs as every kind's mark is: to take, to hand in, under way, done. Under way is the
-- hand-in mark greyed, as the game's own quest frames draw a quest taken and not yet complete (the grey
-- "?"); the game's in-progress atlas draws three yellow dots, which read as a row still waiting ("…",
-- §3 of ui-style.md: R16 brd-3, "quest rows show ••• instead of quest icons")
Style.QUEST = { offered = "QuestNormal", ready = "QuestTurnin", log = "wc-quest-under-way", done = "common-icon-checkmark" }
-- marks of ours that are a game atlas drawn with a tint: Style.Mark(name) -> the atlas the game draws
-- and the tint ({ r, g, b, a } over it desaturated; nil: drawn as it is). Every drawer of a mark asks it
-- (Style.Icon, row:SetIcon, the Compendium's rows): a mark of ours is never handed to the game itself
local MARKS = { [Style.QUEST.log] = { atlas = Style.QUEST.ready, tint = { 0.62, 0.62, 0.62, 1 } } }
function Style.Mark(name)
	local m = name and MARKS[name]
	if m then return m.atlas, m.tint end
	return name, nil
end
function Style.IconKind(icon, atlas)
	if not icon then return nil end
	if atlas then return "glyph" end
	if type(icon) == "number" then return "art" end
	return tostring(icon):lower():find("^interface[\\/]icons[\\/]") and "art" or "glyph"
end
function Style.Icon(owner, tex, icon, atlas, box)
	if not icon then
		tex:Hide()
		if tex.rim then tex.rim:Hide() end
		if tex.line then tex.line:SetShown(false) end
		return
	end
	local art = Style.IconKind(icon, atlas) == "art"
	local rimmed, lined = art and box >= ICON_RIMMED, art and box < ICON_RIMMED
	local tint
	if atlas then
		local name
		name, tint = Style.Mark(icon)
		tex:SetAtlas(name)
	else
		tex:SetTexture(icon)
		if art then tex:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP) else tex:SetTexCoord(0, 1, 0, 1) end
	end
	local size = box - (rimmed and 2 * ICON_RIM or lined and 2 * Style.Snap(owner, Style.HAIR) or 0)
	tex:SetSize(size, size)
	-- a mark's tint (Style.Mark) is its own; one drawn before on this texture leaves with it
	if tint or tex.markTint then
		tex:SetDesaturated(tint ~= nil)
		local c = tint or { 1, 1, 1, 1 }
		tex:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
	end
	tex.markTint = tint
	tex:Show()
	if rimmed and not tex.rim then
		tex.rim = WC.ChildFrame("Frame", owner, true)
		tex.rim:SetAllPoints(tex)
		tex.rimArt = Style.BarkRim(tex.rim, -ICON_RIM, -ICON_RIM, -ICON_RIM, -ICON_RIM)
	end
	if lined and not tex.line then tex.line = Style.Hairframe(owner, tex, ICON_LINE, true) end
	if tex.rim then
		tex.rim:SetShown(rimmed)
		tex.rim:SetAlpha(tex:GetAlpha())
	end
	if tex.line then
		tex.line:SetShown(lined)
		tex.line:SetAlpha(tex:GetAlpha())
	end
end
function Style.IconAlpha(tex, a)
	tex:SetAlpha(a)
	if tex.rim then tex.rim:SetAlpha(a) end
	if tex.line then tex.line:SetAlpha(a) end
end
-- Every bar of ours (tools/make_bar_art.py, round 2's pick, Silk in Cut): Style.Bar(parent,
-- height, spark) -> bar, a frame `height` tall placed by its maker; bar.fill the StatusBar (tint it,
-- through bar:Value) on the frame's fill rectangle, the Bed under it, the Cut frame over it, its caps
-- height/2 wide; with spark, the additive glow on the fill's leading edge, lit while it is part way.
local BAR_ART = ART .. "Bar-"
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
		self:Value(math.min(done, total), math.max(1, total))
		text:SetText(words or "")
	end
	function bar:End(callback)
		reset()
		self:Value(1, 1)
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

-- How long ago a time was, as every page of ours says it: "just now", "40 min ago", "10 h ago",
-- "3 d ago", to the nearest. One time's age: a list of times some hour apart says each by its
-- clock (Style.Clock), since ages said to the hour repeat and skip whichever way they are rounded
-- (Blizzard's hourly reads come 47 to 63 minutes apart: the player's list read 8, 8, 10 h ago)
Style.AGE_SAMPLE = "90 min ago" -- longest minute age before the switch to hours
function Style.Ago(t)
	local s = math.max(0, time() - t)
	if s < 90 then return "just now" end
	if s < 5400 then return ("%d min ago"):format(math.floor(s / 60 + 0.5)) end
	if s < 172800 then return ("%d h ago"):format(math.floor(s / 3600 + 0.5)) end
	return ("%d d ago"):format(math.floor(s / 86400 + 0.5))
end
-- A time of day as the game's clock says it (its 24-hour setting): "14:05", "2:05 PM"
function Style.Clock(t)
	if GetCVarBool("timeMgrUseMilitaryTime") then return date("%H:%M", t) end
	return (date("%I:%M %p", t):gsub("^0", ""))
end
-- the same for an hour and minute of the day (a sale pending's money, due at the invoice's hour)
function Style.ClockAt(hour, minute)
	if GetCVarBool("timeMgrUseMilitaryTime") then return ("%02d:%02d"):format(hour, minute) end
	return ("%d:%02d %s"):format((hour - 1) % 12 + 1, minute, hour < 12 and "AM" or "PM")
end

-- Money in columns: gold, silver and copper each in a field of its own, so prices set one under
-- another on their right edge stand coin under coin (the game's own string let silver stand under
-- copper). Every coin under the largest one there is stands, a coin of none as "00" (the player,
-- 2026-12-09: "9s" with a blank beside it, never; 6g 00s 10c, 9s 00c), and none over it (48c);
-- under a higher coin silver and copper are fields two figures wide; figures are set tabular (the
-- face's "1" is narrower than its other figures: it is given the difference), the room before a
-- lone figure Blizzard's transparent spacer as a texture in the text. With inline true (standalone
-- headline or prose values not aligned in a price column), the same zero-coin rule holds without
-- the column-alignment spacers (which otherwise open a wide gap before a lone figure, especially
-- at 20 pt title size). The one money of our pages, in columns and among words alike.
do
	local COIN = "|TInterface\\MoneyFrame\\UI-%sIcon:14:14:2:0|t"
	local function gap(w) return ("|TInterface\\Common\\spacer:1:%d|t"):format(w) end
	local FIGURE, ONE = 8, gap(1) .. "1" .. gap(1) -- a figure's width as a texture in text; a "1" as wide
	local function figures(n, field, inline)
		local said = n == 0 and field == 2 and "00" or tostring(n)
		if inline then return said end
		return gap(FIGURE):rep(math.max(0, field - #said)) .. (said:gsub("1", ONE))
	end
	function Style.Money(copper, inline)
		copper = math.max(0, math.floor(copper + 0.5))
		local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
		local out = {}
		if g > 0 then out[#out + 1] = figures(g, 0, inline) .. COIN:format("Gold") end
		if g > 0 or s > 0 then out[#out + 1] = figures(s, g > 0 and 2 or 0, inline) .. COIN:format("Silver") end
		out[#out + 1] = figures(c, (g > 0 or s > 0) and 2 or 0, inline) .. COIN:format("Copper")
		return table.concat(out, " ")
	end
end

-- A distance in yards and a count, as every page of ours says them: whole yards, thousands
-- grouped as the game groups them (BreakUpLargeNumbers), never another unit
function Style.Count(n)
	n = math.floor(n + 0.5)
	return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end
-- Use the StateRow distance format on each track's own face.
Style.COUNT_SAMPLE = "99,999"
Style.YARD_SAMPLE = Style.COUNT_SAMPLE .. " yd"
function Style.Yards(d) return Style.Count(d) .. " yd" end
-- what a table's cell shows where its value is not known (the Compendium's own mark for the unknown):
-- a column asked for never leaves a table because nothing fills it (the player, 2026-12-11)
Style.UNKNOWN = "?"

-- The window's three sizes of words, each 1.25 times the one under it, and no more (the player,
-- 2026-12-05: sizes a unit apart read as mistakes; Blizzard's own step 10, 12, 14, 16, 20): TITLE
-- (20) where you are, in gold: a page's title, a slab's or a stop's name, a panel's heading; ROW (16)
-- everything read as content: a name, a value, a fact beside the rows, the legend's words, in
-- parchment; CAPTION (13) everything that supports: a second line, an age, a crumb, a chip, a tab's
-- name, parchment at 80%, never a mid-grey; CAPS the same size in gold capitals, a run's label.
-- Fonts of ours on the game's face. Words of two sizes on one line share a baseline: the smaller
-- stands Style.Baseline(larger, smaller) under the larger's middle.
Style.PARCHMENT = { 0.96, 0.92, 0.82 }
Style.CAPTION = { 0.96, 0.92, 0.82, 0.8 }
Style.PANEL_INK = {
	title = { 0.97, 0.85, 0.58 },
	paper = { 0.94, 0.90, 0.81 },
	body = { 0.82, 0.79, 0.72 },
	mute = { 0.70, 0.68, 0.63 },
	good = { 0.57, 0.82, 0.59 },
}
Style.BRASS = { 0.78, 0.54, 0.28 }
Style.SAGE = { 0.46, 0.72, 0.50 }
Style.SAGE_TEXT = { 0.57, 0.82, 0.59 }
Style.AMBER_TEXT = { 0.90, 0.69, 0.39 }
Style.BAR_GOLD = { 0.78, 0.62, 0.32 }
Style.PARA_GAP = 7
Style.LINE_SPACING = 3
-- how many: the chart's volume strip and a rung's depth bar (cool, never the selection's bronze)
Style.VOLUME = { 0.55, 0.68, 0.82 }
Style.GOLD = { 1, 0.82, 0 }
-- a value's tone as a colour where a change is drawn: better green, worse red (WC.Lines' facts and table
-- cells; Style.GOOD and BAD are text escapes for words)
Style.TONE = { good = { 0.55, 0.92, 0.55 }, bad = { 1, 0.5, 0.42 } }
Style.FONT = { title = "WowCompanionFontTitle", row = "WowCompanionFontRow", caption = "WowCompanionFontCaption",
	caps = "WowCompanionFontCaps", body = "WowCompanionFontBody", bodySmall = "WowCompanionFontBodySmall" }
Style.PANEL_FONT = {}
do
	local face = GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont() or [[Fonts\FRIZQT__.TTF]]
	local function font(name, size, colour, shadowAlpha)
		local f = _G[name] or CreateFont(name)
		if f.SetFont then f:SetFont(face, size, "") end
		if f.SetTextColor then f:SetTextColor(colour[1], colour[2], colour[3], colour[4] or 1) end
		if f.SetShadowOffset then f:SetShadowOffset(1, -1) end
		if f.SetShadowColor then f:SetShadowColor(0, 0, 0, shadowAlpha or 0.9) end
		return name
	end
	font(Style.FONT.title, 20, Style.GOLD)
	font(Style.FONT.row, 16, Style.PARCHMENT)
	font(Style.FONT.caption, 13, Style.CAPTION)
	font(Style.FONT.caps, 13, Style.GOLD)
	-- Panel typography unified on FRIZQT__.TTF (shadow 1,-1 @ .85); Chat keeps ARIALN in Transcript.lua.
	font(Style.FONT.body, 14, Style.PANEL_INK.paper, 0.85)
	font(Style.FONT.bodySmall, 12, Style.PANEL_INK.body, 0.85)
	for _, size in ipairs({ 10, 11, 12, 13, 14, 15, 16 }) do
		if size == 14 then
			Style.PANEL_FONT[size] = Style.FONT.body
		elseif size == 12 then
			Style.PANEL_FONT[size] = Style.FONT.bodySmall
		else
			Style.PANEL_FONT[size] = font("WowCompanionPanelFont" .. size, size, Style.PANEL_INK.paper, 0.85)
		end
	end
end
function Style.PanelFont(size)
	return Style.PANEL_FONT[size] or Style.FONT.body
end
-- Inline reading emphasis: **bold** -> warm illuminated parchment, `code` -> Chat ice-blue.
function Style.Rich(text)
	text = tostring(text or "")
	text = text:gsub("%*%*([^*\n]+)%*%*", "|cffffdfa2%1|r")
	text = text:gsub("`([^`\n]+)`", "|cff9ad5ff%1|r")
	return text
end
Style.SIZE = { title = 20, row = 16, caption = 13 }
-- how far under a larger word's middle a smaller one's middle stands on the same baseline: the
-- game's face sets its baseline about 0.29 of its size over its box's foot, its box 1.0 of its size
function Style.Baseline(larger, smaller) return (larger - smaller) * 0.21 end
-- Words centred in a container: the eye centres a word on its lowercase body, its ascenders and
-- descenders balanced over and under it, never on its capitals (centred on the capitals' middle, the
-- first rule here, every title, name and state read low and a title's descender touched the band's
-- foot: the player, 2026-12-05). A font string centred by its box stands with that body under the
-- box's middle: measured at the player's scale, a word's ascender-to-descender middle is 1.5 px
-- under its box's at 20, 1.0 at 16, 0.5 at 13 (the chat's face at 16 as the UI's). So a centred
-- word is raised by that: OPTICAL, in units. Style.Line(size, smaller) -> the y to anchor a word at
-- so its line stands optically centred on its container's middle: size the line's largest word's,
-- smaller this word's when it is a smaller one on that line (on its baseline).
local OPTICAL = { [20] = 1.4, [16] = 0.9, [13] = 0.5 }
function Style.Line(size, smaller)
	return (OPTICAL[size] or size * 0.06) - (smaller and Style.Baseline(size, smaller) or 0)
end
-- The header band's line: its pictures stand on the band's middle and its title's capitals with
-- them, the capitals' middle on the band's (beside a picture the eye reads a word by its capitals:
-- raised as a list's word is, title and pictures stood 5 px over the band's middle at the player's
-- scale, "misaligned", 2026-12-06). A title's capitals' middle is 0.95 over its box's (measured:
-- 2 px at 2.09 px a unit). Style.HeadLine(smaller) -> the y to anchor a header's word at: the
-- title's, or a smaller word's on the title's baseline.
local HEAD_CAPS = 0.95
function Style.HeadLine(smaller)
	return -HEAD_CAPS - (smaller and Style.Baseline(Style.SIZE.title, smaller) or 0)
end

-- Passive key-value facts in a list (read-only rows in a left-hand column): unboxed and
-- unstriped on the well's stone so read-only data never looks like a clickable row in a
-- Style.Container (docs/ui-style.md §3, §8). Labels stand in Style.LABEL (caption face, baseline-
-- aligned to the value using Style.Baseline's 0.29 baseline-above-bottom ratio), values in
-- Style.PARCHMENT (row face, matching Style.Money coins).
Style.FACT = {
	padX = Style.PANEL_PAD,
	air = Style.CLEAR / 2,
	gap = Style.PANEL_PAD,
	wrapGap = Style.CLEAR / 2,
	rowH = Style.SIZE.row + Style.CLEAR + 2, -- compact single-line fact pitch (22), shorter than a 32-unit button row
	iconSize = 18, -- fits inside rowH with CLEAR/2 margin top and bottom
	topDrop = (Style.SIZE.row - Style.SIZE.caption) * 0.71, -- 1 - 0.29 from Style.Baseline
}

-- Summary: a composed, hierarchical readout for a details pane (under a map or chart), built from
-- the window's own visual language: one quiet Style.Container (no spreadsheet gridlines, no
-- alternating stripes) spanning the full pane width, with an optional domain heading (gold
-- Style.FONT.caps + Style.VineLine "Thin") only when the caller declares one.
-- A live metric declares a sample on its value face and, for a delayed caption, hasSubSlot
-- and an optional subSample. Measure both tracks before deciding which bands fit. Unused
-- space follows the strip, keeping each label close to its value (docs/ui-style.md §2).
--   - Bar entries ({ label, value, share } with numeric share 0..1): full-width progress band
--     with Style.Progress (e.g. Home's Walked). When bar-led (no lead, as on Home), stacked rows
--     beneath align values to the bar's right edge, matching ui-refs/Compendium.png.
--   - Horizontal content-sized strip (wide panes with >=2 groups): each metric (role = "lead" at
--     20 pt title, role = "secondary" at 16 pt row) sizes to its own content with label over value
--     and optional subordinate sub directly underneath, sharing one label top, one exact value
--     baseline (leadDrop = 2.84), and one shared sub baseline. Quiet detail rows (role = "detail"
--     at 13 pt caption) form one compact content-sized block (shared label column + pairGap + value
--     column, top-aligned to the label sightline). A bronze hairline sits midway between groups.
--   - Responsive fallback: if all groups exceed innerW, metric groups stay side-by-side in the top
--     strip while details drop cleanly beneath a horizontal bronze hairline; on narrow panes, bands
--     stack cleanly top-to-bottom keeping every label tight beside its own value.
-- When constrained by maxH, sheds lowest-importance entries first (detail, secondary, heading,
-- lead/bars) and displays optional `facts.more` cue.
-- Combat-safe: uses FontStrings, Style.Container textures, unsnapped hairlines, and
-- WC.ChildFrame-backed heading vine and Style.Progress.
Style.SUMMARY = {
	headH = Style.SIZE.caption + Style.CLEAR * 2 + 1, -- 22: matches BookTab's HEAD_OPEN (13 caps + 4 bottom + 5 top)
	headX = Style.PANEL_PAD,                          -- 8: matches BookTab's section heading inset
	headGap = Style.CLEAR,                            -- 4: matches BookTab's heading-to-container gap
	vineGap = Style.PANEL_PAD,                        -- 8: matches Style.List / BookTab vine gap after label
	padX = Style.PANEL_PAD + Style.CLEAR,             -- 12: matches Style.List INSET (12) and HEAD_PAD row inset
	padY = Style.PANEL_PAD + Style.CLEAR,             -- 12: symmetric vertical container breathing room
	minGroupGap = 2 * (Style.PANEL_PAD + Style.CLEAR), -- 24: padX on each side of a centred vertical hairline
	labelGap = Style.CLEAR,                           -- 4: 1-unit step from label to stacked value
	subGap = Style.CLEAR,                             -- 4: 1-unit step from focal value to subordinate line
	tightGap = Style.CLEAR / 2,                       -- 2: tight step from KV value to its subordinate line (Style.FACT.wrapGap)
	bandGap = Style.PANEL_PAD,                        -- 8: breathing room between stacked bands / around horizontal divider
	rowGap = Style.CLEAR + 2,                         -- 6: secondary row pitch (16 + 6 = 22 = Style.FACT.rowH)
	lineGap = Style.CLEAR,                            -- 4: quiet detail row pitch (13 + 4 = 17)
	pairGap = Style.PANEL_PAD,                        -- 8: tight gap between a KV label column and its value column (Style.FACT.gap)
	barH = 12,                                        -- matches Home's Walked Style.Progress bar height
	barGap = Style.CLEAR,                             -- 4: gap between bar label line and progress bar
	ruleAlpha = Style.CONTAINER_LINE,                 -- 0.30: quiet bronze divider matching Style.Container
	leadDrop = (Style.SIZE.title - Style.SIZE.row) * 0.71, -- 2.84: 16 pt secondary value on 20 pt lead baseline (1 - 0.29)
	topDrop = (Style.SIZE.row - Style.SIZE.caption) * 0.71, -- 2.13: 13 pt caption label on 16 pt row baseline (1 - 0.29)
}
-- Four reading roles unified on FRIZQT__.TTF.
Style.TYPE = {
	display = { font = Style.FONT.title, ink = Style.GOLD },
	lead = { font = Style.FONT.body, ink = Style.PANEL_INK.paper, spacing = Style.LINE_SPACING },
	body = { font = Style.FONT.body, ink = Style.PANEL_INK.body, spacing = Style.LINE_SPACING },
	quiet = { font = Style.FONT.caption, ink = Style.CAPTION },
}
function Style.Type(fs, role)
	local t = Style.TYPE[role]
	fs:SetFontObject(t.font)
	fs:SetTextColor(unpack(t.ink))
	if fs.SetSpacing then fs:SetSpacing(t.spacing or 0) end
end

Style.SURFACE = {
	reading = { 0, 0, 0, 0.28 },
	band = { 0, 0, 0, 0.13 },
	rule = { Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.18 },
}
function Style.StatWell(owner)
	local box = Style.Container(owner)
	box.stone:SetColorTexture(unpack(Style.SURFACE.reading))
	return box
end
function Style.QuietRule(owner, layer, sub)
	local line = Style.Hairline(owner, layer, sub)
	line:SetVertexColor(unpack(Style.SURFACE.rule))
	return line
end
function Style.HeaderBand(owner)
	local band = owner:CreateTexture(nil, "BACKGROUND", nil, 1)
	band:SetColorTexture(unpack(Style.SURFACE.band))
	band:SetAllPoints(owner)
	return band
end
function Style.LayHeadingVine(vine, title, trailing, edge, room)
	vine:ClearAllPoints()
	if room < 2 * Style.VINE_CAP then return vine:Hide() end
	local gap = Style.SUMMARY.vineGap
	vine:SetPoint("LEFT", title, "RIGHT", gap, 0)
	if trailing then vine:SetPoint("RIGHT", trailing, "LEFT", -gap, 0)
	else vine:SetPoint("RIGHT", edge, "RIGHT", 0, 0) end
	vine:Show()
end

function Style.Summary(owner)
	local G = Style.SUMMARY
	local summary = { items = {}, bars = {}, rules = {}, vRules = {}, box = Style.StatWell(owner) }
	summary.box:Hide()
	local probes = {}
	for _, face in ipairs({ "title", "row", "caption", "caps" }) do
		local fs = owner:CreateFontString(nil, "OVERLAY", Style.FONT[face])
		fs:SetAlpha(0)
		fs:SetPoint("TOPLEFT")
		probes[face] = fs
	end
	local function measure(face, text, w)
		if (text or "") == "" then return 0 end
		local fs = probes[face]
		fs:SetWordWrap(w > 0)
		fs:SetMaxLines(w > 0 and 0 or 1)
		fs:SetWidth(w)
		fs:SetText(text)
		return math.ceil(w > 0 and fs:GetStringHeight() or fs:GetStringWidth())
	end
	local function ensureHead()
		if summary.head then return summary.head end
		local h = WC.ChildFrame("Frame", owner, true)
		h:SetHeight(G.headH)
		h.band = Style.HeaderBand(h)
		h.text = h:CreateFontString(nil, "OVERLAY", Style.FONT.caps)
		h.text:SetTextColor(unpack(Style.HEAD))
		h.text:SetJustifyH("LEFT")
		h.text:SetWordWrap(false)
		h.right = h:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
		h.right:SetJustifyH("RIGHT")
		h.right:SetWordWrap(false)
		h.vine = WC.ChildFrame("Frame", h, true)
		h.vine:SetHeight(16)
		Style.VineLine(h.vine, "Thin", false, true, true)
		h:Hide()
		summary.head = h
		return h
	end
	local function textH(face, text, sample, w)
		return math.max(Style.SIZE[face], measure(face, text, w), measure(face, sample, w))
	end
	local function sizeLeadBlock(it, colW)
		local lh = it.hasLabel and math.max(Style.SIZE.caption, measure(it.hasValue and "caption" or it.vFace, it.label, colW)) or 0
		local vh = it.hasValue and textH(it.vFace, it.value, it.sample, colW) or 0
		local sh = it.hasSub and textH("caption", it.sub, it.subSample, colW) or 0
		local h = (it.hasLabel and it.hasValue and (lh + G.labelGap + vh) or (it.hasValue and vh or lh))
			+ (it.hasSub and (G.subGap + sh) or 0)
		return { item = it, w = colW, lh = lh, vh = vh, sh = sh, h = h }
	end
	local function layKVGroup(list, availW)
		local labelW, valW, unpairedW = 0, 0, 0
		for _, it in ipairs(list) do
			if it.hasLabel and it.hasValue then
				labelW = math.max(labelW, it.lw)
				valW = math.max(valW, math.max(it.vw, it.sw))
			else
				unpairedW = math.max(unpairedW, it.lw, it.vw, it.sw)
			end
		end
		local sharedInline = labelW > 0 and (labelW + G.pairGap + valW <= availW)
		local rows = {}
		for _, it in ipairs(list) do
			local pair = it.hasLabel and it.hasValue
			local inline = pair and (sharedInline or it.lw + G.pairGap + it.vw <= availW)
			local colLabelW = sharedInline and labelW or it.lw
			local valColW = inline and math.max(1, availW - colLabelW - G.pairGap) or availW
			local lh, vh, sh = 0, 0, 0
			if inline then
				lh = Style.SIZE.caption
				vh = Style.SIZE[it.vFace]
			else
				if it.hasLabel then lh = math.max(Style.SIZE.caption, measure(pair and "caption" or it.vFace, it.label, availW)) end
				if it.hasValue then vh = textH(it.vFace, it.value, it.sample, availW) end
			end
			if it.hasSub then sh = textH("caption", it.sub, it.subSample, inline and valColW or availW) end
			local baseH = inline and math.max(lh, vh) or (pair and (lh + G.labelGap + vh) or (it.hasValue and vh or lh))
			local h = baseH + (it.hasSub and (G.tightGap + sh) or 0)
			rows[#rows + 1] = {
				item = it, inline = inline, colLabelW = colLabelW, valColW = valColW,
				lh = lh, vh = vh, sh = sh, baseH = baseH, h = h,
			}
		end
		local natW = math.max(labelW > 0 and (labelW + G.pairGap + valW) or 0, unpairedW)
		return {
			rows = rows, labelW = labelW, valW = valW,
			w = math.min(availW, natW), natW = natW,
		}
	end
	local function rowsHeight(rows, gap)
		local h = 0
		for i, r in ipairs(rows) do h = h + r.h + (i > 1 and gap or 0) end
		return h
	end
	local function buildStrip(metricItems, detItems, innerW)
		local groups = {}
		local hasLead, hasLabel, hasSub = false, false, false
		for _, it in ipairs(metricItems) do
			if it.role == "lead" then hasLead = true end
			if it.hasLabel then hasLabel = true end
			if it.hasSub then hasSub = true end
			groups[#groups + 1] = { kind = "metric", item = it, w = it.need }
		end
		local detGroup
		if detItems and #detItems > 0 then
			detGroup = layKVGroup(detItems, innerW)
			detGroup.h = rowsHeight(detGroup.rows, G.lineGap)
			groups[#groups + 1] = { kind = "detail", group = detGroup, w = detGroup.natW }
		end
		if #groups < 2 then return nil end
		local sumW = 0
		for _, g in ipairs(groups) do sumW = sumW + g.w end
		if sumW + (#groups - 1) * G.minGroupGap > innerW then return nil end
		local labelH = hasLabel and Style.SIZE.caption or 0
		local valH = hasLead and Style.SIZE.title or Style.SIZE.row
		local subH = hasSub and Style.SIZE.caption or 0
		local metricH = #metricItems > 0 and ((labelH > 0 and (labelH + G.labelGap) or 0) + valH + (subH > 0 and (G.subGap + subH) or 0)) or 0
		local detH = detGroup and detGroup.h or 0
		return {
			kind = "strip", groups = groups,
			hasLead = hasLead, labelH = labelH, valH = valH, subH = subH,
			h = math.max(metricH, detH),
		}
	end
	local function plan(facts, w, maxH)
		if not facts or #facts == 0 or w < 1 or (maxH and maxH <= 0) then return nil end
		local innerW = math.max(1, w - 2 * G.padX)
		local heading = type(facts.heading) == "string" and facts.heading ~= "" and facts.heading:upper() or nil
		local headingRight = heading and type(facts.headingRight) == "string" and facts.headingRight ~= "" and facts.headingRight or nil
		local bars, leads, secs, details = {}, {}, {}, {}
		for _, r in ipairs(facts) do
			local label, value, sub = r[1] or "", r[2] or "", r.sub or ""
			local share = type(r[3]) == "number" and r[3] or (type(r.share) == "number" and r.share or nil)
			local role = share and "bar" or r.role or "secondary"
			local hasLabel, hasValue, hasSub = label ~= "", value ~= "", sub ~= "" or r.hasSubSlot
			if hasLabel or hasValue or hasSub then
				local vFace = role == "lead" and "title" or (role == "detail" and "caption" or "row")
				local lw = hasLabel and measure((hasValue or role == "detail") and "caption" or vFace, label, 0) or 0
				local vw = math.max(measure(vFace, value, 0), measure(vFace, r.sample, 0))
				local sw = math.max(measure("caption", sub, 0), measure("caption", r.subSample, 0))
				local entry = {
					label = label, value = value, sub = sub, sample = r.sample, subSample = r.subSample,
					hasLabel = hasLabel, hasValue = hasValue, hasSub = hasSub,
					role = role, vFace = vFace, share = share, tone = r.tone, dim = r.dim,
					lw = lw, vw = vw, sw = sw, need = math.max(lw, vw, sw),
				}
				if role == "bar" then bars[#bars + 1] = entry
				elseif role == "lead" then leads[#leads + 1] = entry
				elseif role == "detail" then details[#details + 1] = entry
				else secs[#secs + 1] = entry end
			end
		end
		if #bars == 0 and #leads == 0 and #secs == 0 and #details == 0 then return nil end
		local barPlans = {}
		for _, b in ipairs(bars) do
			local below, lh, vh = 0, Style.SIZE.caption, Style.SIZE.row
			if b.hasLabel and b.hasValue and b.lw + G.pairGap + b.vw + 1 > innerW then
				lh = math.max(Style.SIZE.caption, measure("caption", b.label, innerW))
				vh = textH("row", b.value, b.sample, innerW)
				below = lh + G.labelGap
			end
			local headH = below > 0 and (below + vh) or math.max(Style.SIZE.row, b.hasLabel and measure("caption", b.label, innerW) or 0)
			barPlans[#barPlans + 1] = { item = b, below = below, headH = headH, h = headH + G.barGap + G.barH }
		end
		local showHeading = heading ~= nil
		local function buildBands()
			local bands, stripBand = {}, nil
			if #barPlans > 0 then bands[#bands + 1] = { kind = "bars", rows = barPlans, h = rowsHeight(barPlans, G.rowGap) } end
			-- Bar-led layouts with no lead (e.g. Home) stack right-aligned KV rows under the full-width bar.
			local barLed = #barPlans > 0 and #leads == 0
			local metrics = {}
			for _, l in ipairs(leads) do metrics[#metrics + 1] = l end
			for _, s in ipairs(secs) do metrics[#metrics + 1] = s end
			local detUsedInStrip = false
			if not barLed then
				-- Tier 1: all metric groups + detail group on one horizontal content-sized strip
				stripBand = buildStrip(metrics, details, innerW)
				if stripBand then
					detUsedInStrip = #details > 0
				elseif #metrics >= 2 and #details > 0 then
					-- Tier 2: metric groups side-by-side in the strip, details below a horizontal hairline
					stripBand = buildStrip(metrics, nil, innerW)
				end
			end
			if stripBand then
				bands[#bands + 1] = stripBand
				if #details > 0 and not detUsedInStrip then
					local dg = layKVGroup(details, innerW)
					dg.h = rowsHeight(dg.rows, G.lineGap)
					bands[#bands + 1] = { kind = "detail", group = dg, h = dg.h }
				end
			else
				if #leads > 0 then
					local leadBlocks = {}
					for _, l in ipairs(leads) do leadBlocks[#leadBlocks + 1] = sizeLeadBlock(l, innerW) end
					bands[#bands + 1] = { kind = "lead", rows = leadBlocks, h = rowsHeight(leadBlocks, G.rowGap) }
				end
				if #secs > 0 then
					local sg = layKVGroup(secs, innerW)
					sg.h = rowsHeight(sg.rows, G.rowGap)
					bands[#bands + 1] = { kind = "secondary", group = sg, h = sg.h }
				end
				if #details > 0 then
					local dg = layKVGroup(details, innerW)
					dg.h = rowsHeight(dg.rows, G.lineGap)
					bands[#bands + 1] = { kind = "detail", group = dg, h = dg.h }
				end
			end
			local boxH, headH = 0, 0
			if #bands > 0 then
				boxH = 2 * G.padY
				for i, b in ipairs(bands) do boxH = boxH + b.h + (i > 1 and 2 * G.bandGap or 0) end
				headH = showHeading and G.headH or 0
			end
			return bands, stripBand, headH, boxH, headH + boxH
		end
		local bands, stripBand, headH, boxH, totalH = buildBands()
		local cue, cueH = nil, 0
		local eps = 1e-3
		if maxH and totalH > maxH + eps then
			local needCue = facts.more ~= nil
			local cH = needCue and (2 * G.bandGap + Style.SIZE.caption) or 0
			local trimmed = false
			-- Shed lowest-importance entries first: detail rows, then secondary rows, then heading, then lead/bars
			local function budget() return maxH + eps - (trimmed and cH or 0) end
			local function trimList(list)
				while #list > 0 and totalH > budget() do
					table.remove(list)
					trimmed = true
					bands, stripBand, headH, boxH, totalH = buildBands()
				end
			end
			trimList(details)
			trimList(secs)
			if totalH > budget() and showHeading then
				showHeading = false
				bands, stripBand, headH, boxH, totalH = buildBands()
			end
			trimList(leads)
			trimList(barPlans)
			if trimmed and needCue and totalH > 0 and totalH + cH <= maxH + eps then
				cue, cueH = facts.more, cH
				boxH = boxH + cH
				totalH = totalH + cH
			elseif totalH > maxH + eps then
				return nil
			end
			if totalH <= 0 then return nil end
		end
		local groupWidths = {}
		if stripBand then
			for i, g in ipairs(stripBand.groups) do groupWidths[i] = g.w end
		end
		return {
			bands = bands, beside = stripBand ~= nil, innerW = innerW,
			groupGap = stripBand and G.minGroupGap or 0, groupWidths = groupWidths,
			heading = showHeading and heading or nil, headingRight = showHeading and headingRight or nil,
			headH = headH, boxH = boxH, cue = cue, cueH = cueH, totalH = totalH,
			nBars = #barPlans, nLeads = #leads, nSecs = #secs, nDetails = #details,
		}
	end
	function summary:Measure(facts, w)
		local p = plan(facts, w)
		return p and p.totalH or 0
	end
	function summary:EachText(visit)
		if self.head and self.head:IsShown() then
			visit(self.head.text)
			visit(self.head.right)
		end
		for _, f in ipairs(self.items) do
			visit(f.label)
			visit(f.value)
			visit(f.sub)
		end
	end
	function summary:Hide()
		self.box:Hide()
		if self.head then self.head:Hide() end
		for _, f in ipairs(self.items) do f.label:Hide(); f.value:Hide(); f.sub:Hide() end
		for _, b in ipairs(self.bars) do b:Hide() end
		for _, r in ipairs(self.rules) do r:Hide() end
		for _, r in ipairs(self.vRules) do r:Hide() end
		self.layout = nil
	end
	function summary:Plan(facts, w, maxH) return plan(facts, w, maxH) end
	function summary:Set(facts, x, top, w, maxH)
		return self:Paint(plan(facts, w, maxH), x, top, w)
	end
	function summary:Paint(p, x, top, w)
		if not p then
			self:Hide()
			return top
		end
		if p.heading then
			local h = ensureHead()
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", owner, "TOPLEFT", x, top)
			h:SetSize(w, G.headH)
			local rightW = p.headingRight and measure("caption", p.headingRight, 0) or 0
			local maxTextW = math.max(1, w - 2 * G.headX - (rightW > 0 and (rightW + G.vineGap) or 0))
			local textW = math.min(maxTextW, measure("caps", p.heading, 0))
			h.text:ClearAllPoints()
			h.text:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", G.headX, G.headGap)
			h.text:SetWidth(textW)
			h.text:SetText(p.heading)
			h.right:ClearAllPoints()
			h.right:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", -G.headX, G.headGap)
			h.right:SetText(p.headingRight or "")
			h.right:SetShown(p.headingRight ~= nil)
			local vineRoom = w - G.headX - textW - G.vineGap - (rightW > 0 and (G.headX + rightW + G.vineGap) or 0)
			Style.LayHeadingVine(h.vine, h.text, p.headingRight and h.right, h, vineRoom)
			h:Show()
		elseif self.head then
			self.head:Hide()
		end
		local boxTop = top - p.headH
		self.box:Set(x, boxTop, w, p.boxH)
		local x0 = x + G.padX
		local usedT, usedB, usedR, usedV = 0, 0, 0, 0
		local function nextSlot()
			usedT = usedT + 1
			local f = self.items[usedT]
			if not f then
				f = {
					label = owner:CreateFontString(nil, "OVERLAY", Style.FONT.caption),
					value = owner:CreateFontString(nil, "OVERLAY", Style.FONT.row),
					sub = owner:CreateFontString(nil, "OVERLAY", Style.FONT.caption),
				}
				self.items[usedT] = f
			end
			return f
		end
		local function setFS(fs, face, text, colour, px, py, pw, just, wrap)
			fs:SetFontObject(Style.FONT[face])
			fs:SetJustifyH(just or "LEFT")
			fs:SetWordWrap(wrap and true or false)
			fs:SetMaxLines(wrap and 0 or 1)
			fs:SetWidth(pw)
			fs:SetText(text)
			fs:SetTextColor(colour[1], colour[2], colour[3], colour[4] or 1)
			fs:ClearAllPoints()
			fs:SetPoint(just == "RIGHT" and "TOPRIGHT" or "TOPLEFT", owner, "TOPLEFT", px, py)
			fs:Show()
		end
		local function valueColor(it, fallback)
			if it.tone and Style.TONE[it.tone] then return Style.TONE[it.tone] end
			if it.dim then return Style.CAPTION end
			return fallback
		end
		local function putRule(ry)
			usedR = usedR + 1
			local r = self.rules[usedR] or Style.Hairline(owner, "ARTWORK")
			self.rules[usedR] = r
			r:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], G.ruleAlpha)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", owner, "TOPLEFT", x0, ry)
			r:SetWidth(p.innerW)
			r:Fit()
			r:Show()
		end
		local function putVRule(vx, vy, vh)
			usedV = usedV + 1
			local r = self.vRules[usedV]
			if not r then
				r = Style.Unsnapped(owner:CreateTexture(nil, "ARTWORK"))
				r:SetColorTexture(1, 1, 1, 1)
				self.vRules[usedV] = r
			end
			r:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], G.ruleAlpha)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", owner, "TOPLEFT", vx, vy)
			r:SetSize(Style.Snap(owner, Style.HAIR), vh)
			r:Show()
		end
		local function drawLead(cell, px, py)
			local it, f = cell.item, nextSlot()
			f.role = it.role
			local cy = py
			if it.hasLabel and it.hasValue then
				setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL, px, cy, cell.w, "LEFT", true)
				cy = cy - cell.lh - G.labelGap
				setFS(f.value, it.vFace, it.value, valueColor(it, Style.PARCHMENT), px, cy, cell.w, "LEFT", true)
				cy = cy - cell.vh
			elseif it.hasLabel then
				setFS(f.label, it.vFace, it.label, valueColor(it, Style.PARCHMENT), px, cy, cell.w, "LEFT", true)
				f.value:Hide()
				cy = cy - cell.lh
			else
				setFS(f.label, it.vFace, it.value, valueColor(it, Style.PARCHMENT), px, cy, cell.w, "LEFT", true)
				f.value:Hide()
				cy = cy - cell.vh
			end
			if it.sub ~= "" then
				setFS(f.sub, "caption", it.sub, Style.CAPTION, px, cy - G.subGap, cell.w, "LEFT", true)
			else
				f.sub:Hide()
			end
		end
		local function drawKVGroup(group, gap, rx, ry, rw)
			local cy = ry
			for rIdx, row in ipairs(group.rows) do
				if rIdx > 1 then cy = cy - gap end
				local it, f = row.item, nextSlot()
				f.role = it.role
				local fallback = it.role == "detail" and Style.CAPTION or Style.PARCHMENT
				local drop = it.vFace == "row" and G.topDrop or 0
				if row.inline then
					setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL,
						rx, cy - drop, math.min(rw, it.lw), "LEFT", false)
					local vx = rx + row.colLabelW + G.pairGap
					setFS(f.value, it.vFace, it.value, valueColor(it, fallback),
						vx, cy, math.min(row.valColW, it.vw), "LEFT", false)
					if it.sub ~= "" then
						local subFits = it.sw <= row.valColW
						setFS(f.sub, "caption", it.sub, Style.CAPTION,
							vx, cy - row.baseH - G.tightGap,
							subFits and it.sw or row.valColW, "LEFT", not subFits)
					else
						f.sub:Hide()
					end
				else
					local wy = cy
					if it.hasLabel and it.hasValue then
						setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL, rx, wy, rw, "LEFT", true)
						wy = wy - row.lh - G.labelGap
						setFS(f.value, it.vFace, it.value, valueColor(it, fallback), rx, wy, rw, "LEFT", true)
						wy = wy - row.vh
					else
						local text = it.hasLabel and it.label or it.value
						setFS(f.label, it.vFace, text, valueColor(it, fallback), rx, wy, rw, "LEFT", true)
						f.value:Hide()
						wy = wy - row.baseH
					end
					if it.sub ~= "" then
						setFS(f.sub, "caption", it.sub, Style.CAPTION, rx, wy - G.tightGap, rw, "LEFT", true)
					else
						f.sub:Hide()
					end
				end
				cy = cy - row.h
			end
			return cy
		end
		local y = boxTop - G.padY
		for bIdx, band in ipairs(p.bands) do
			if bIdx > 1 then
				putRule(y - G.bandGap)
				y = y - 2 * G.bandGap
			end
			if band.kind == "bars" then
				for rIdx, bp in ipairs(band.rows) do
					if rIdx > 1 then y = y - G.rowGap end
					local it, f = bp.item, nextSlot()
					f.role = it.role
					local inline = it.hasLabel and it.hasValue and bp.below == 0
					local drop = inline and G.topDrop or 0
					if it.hasLabel then
						setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL,
							x0, y - drop, inline and math.min(p.innerW, it.lw) or p.innerW, "LEFT", not inline)
					else
						f.label:Hide()
					end
					if it.hasValue then
						setFS(f.value, "row", it.value, valueColor(it, Style.PARCHMENT),
							inline and (x0 + p.innerW) or x0, inline and y or (y - bp.below),
							inline and math.min(p.innerW, it.vw) or p.innerW, inline and "RIGHT" or "LEFT", not inline)
					else
						f.value:Hide()
					end
					f.sub:Hide()
					usedB = usedB + 1
					local bar = self.bars[usedB] or Style.Progress(owner)
					self.bars[usedB] = bar
					bar:SetHeight(G.barH)
					bar:ClearAllPoints()
					bar:SetPoint("TOPLEFT", owner, "TOPLEFT", x0, y - bp.headH - G.barGap)
					bar:SetWidth(p.innerW)
					bar:Set(it.share * 100, 100, "")
					bar:Show()
					y = y - bp.h
				end
			elseif band.kind == "strip" then
				local gx = x0
				local valY = y - (band.labelH > 0 and (band.labelH + G.labelGap) or 0)
				local subY = valY - band.valH - G.subGap
				for gIdx, g in ipairs(band.groups) do
					if gIdx > 1 then
						putVRule(gx + G.padX, y, band.h)
						gx = gx + G.minGroupGap
					end
					if g.kind == "metric" then
						local it, f = g.item, nextSlot()
						f.role = it.role
						local vDrop = (band.hasLead and it.vFace == "row") and G.leadDrop or 0
						if it.hasLabel and it.hasValue then
							setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL,
								gx, y, it.lw, "LEFT", false)
							setFS(f.value, it.vFace, it.value, valueColor(it, Style.PARCHMENT),
								gx, valY - vDrop, it.vw, "LEFT", false)
						elseif it.hasLabel then
							setFS(f.label, it.vFace, it.label, valueColor(it, Style.PARCHMENT),
								gx, valY - vDrop, it.lw, "LEFT", false)
							f.value:Hide()
						else
							setFS(f.label, it.vFace, it.value, valueColor(it, Style.PARCHMENT),
								gx, valY - vDrop, it.vw, "LEFT", false)
							f.value:Hide()
						end
						if it.sub ~= "" then
							setFS(f.sub, "caption", it.sub, Style.CAPTION, gx, subY, it.sw, "LEFT", false)
						else
							f.sub:Hide()
						end
					else
						drawKVGroup(g.group, G.lineGap, gx, y, g.w)
					end
					gx = gx + g.w
				end
				y = y - band.h
			elseif band.kind == "lead" then
				for rIdx, cell in ipairs(band.rows) do
					if rIdx > 1 then y = y - G.rowGap end
					drawLead(cell, x0, y)
					y = y - cell.h
				end
			elseif band.kind == "secondary" then
				y = drawKVGroup(band.group, G.rowGap, x0, y, p.innerW)
			elseif band.kind == "detail" then
				y = drawKVGroup(band.group, G.lineGap, x0, y, p.innerW)
			end
		end
		if p.cue then
			putRule(y - G.bandGap)
			y = y - 2 * G.bandGap
			local f = nextSlot()
			f.role = "cue"
			setFS(f.label, "caption", p.cue, Style.CAPTION, x0, y, p.innerW, "LEFT", false)
			f.value:Hide()
			f.sub:Hide()
		end
		for i = usedT + 1, #self.items do
			self.items[i].label:Hide()
			self.items[i].value:Hide()
			self.items[i].sub:Hide()
		end
		for i = usedB + 1, #self.bars do self.bars[i]:Hide() end
		for i = usedR + 1, #self.rules do self.rules[i]:Hide() end
		for i = usedV + 1, #self.vRules do self.vRules[i]:Hide() end
		self.layout = {
			beside = p.beside,
			width = w,
			innerW = p.innerW,
			groupGap = p.groupGap,
			groupWidths = p.groupWidths,
			groups = #p.groupWidths,
			height = p.totalH,
			headH = p.headH,
			boxH = p.boxH,
			hasHeading = p.heading ~= nil,
			bars = p.nBars,
			leads = p.nLeads,
			secondary = p.nSecs,
			details = p.nDetails,
			bands = #p.bands,
			rules = usedR,
			vRules = usedV,
			hasVRule = usedV > 0,
		}
		return top - p.totalH
	end
	return summary
end

-- A scrolling list's rows, each a name (row.text, up to two lines) over a line of detail (row.detail)
-- or, inline (a page's full-width rows), the detail in a column of its own on the name's line; an icon
-- at the left, a value at the right, a chevron when it opens a place. Rows lie on the page's own stone:
-- a hairline under each; the chosen one lit as the profile asks, "the same structure, only lit": a
-- bronze wash across it, a bronze line at its top and foot, its name in gold, findable at a glance
-- (the visual critique, round 1). A dim row reads as disabled whole-row (the player, 2026-12-06:
-- "dim means can't act now"): its icon desaturated and dimmed, its name, detail, right-hand value,
-- coins and chevron all greyed in WoW's disabled colour (GRAY_FONT_COLOR), its own fill and lines
-- quieter, never a gold or lit look, and inert to the mouse (no hover light, no press); one
-- function (applyRowDim) applies and removes it for every element a row has (a state row, an errand,
-- is never dim: Style.StateRow). A run's label is no
-- band and no stop: its words in small gold capitals
-- on a thin vine across the list, room above it, starting on the rows' icons' line.
-- WC.Style.List(content, onChoose, onOpen, onMenu). A list of any length is whole: list:Lay(entries,
-- y, gap, indent, inline, fill) lays every entry as numbers from y down (each its height from its words
-- at the list's width, list.tops[i] and list.labelTops[i] its row's and its label's { y, h }; indent in
-- from the left: room for a spine; inline: the detail on the name's line, as an entry's own inline
-- does) and returns the y under them; frames are made only for the entries within a view's height of
-- the view, list:View(at, h) (how far down the content is scrolled, the view's height), a pool of rows
-- as many as that holds (the Compendium's lists, UI.slots: a shelf of thousands made a frame a row).
-- fill(row, entry, i) gives a row its content as it is painted: row:SetLines(name, detail),
-- row:SetChosen(on), row:SetDim(on), row:SetHint(on) (a field's words are its hint: nothing typed),
-- row:SetIcon(icon, atlas, size, tint) (tint: { r, g, b, a } the
-- art greyed and coloured, the window's palette over a game's green), row:SetRight(text),
-- row:SetState(state) (a state row, Style.StateRow: an entry's state = { words, tone, count, away }),
-- row:SetChevron(on), row:SetBar(share, colour) a bar behind the row as long as its share of the run
-- (a rung's quantity), row:SetMark(colour) a 2 wide bar down the row's left (bought through, yours),
-- row:SetField(on) a sunk field (a box to type in; on "search": with the magnifier), row:SetArea(on)
-- the field several lines tall (Style.AREA_LINES, its words wrapping), row:SetSlots(slots,
-- chosen) a grid of item slots in place of its words (Style.SlotGrid); row.face for the caller's own
-- marks; row:SetInert(on) a row that does nothing (no light under the pointer, a click ignored);
-- row.noHover, then Style.HoverRefresh(row): a row that responds but takes no hover light (a grid
-- of slots, a field: their own parts light);
-- row:SetHold(hold, wait, landedAt) the hold on it and its answer (Style.Charge);
-- row.entry what the callbacks are given. list.painted[i] is entry i's row while it is painted,
-- list:RowOf(ident) the painted row of the entry with that identity (Style.Ident: the
-- key, then "key#2"... the same key's next rows). A mouse gesture has one operation: select a thing, open it
-- on double-click, activate a door or command, or open the row menu. Its target and terms
-- must survive from mouse-down to dispatch. An entry's label is a
-- label over it (never a stop, never opened or closed: the player, 2026-12-04, a group is never a row).
local PAD, GAP, INSET = 8, 2, 12 -- the words' inset top and bottom, between the lines, from the left
-- Reserve the full two-line name when the game can deliver it after the row is drawn.
Style.LIST_NAME_H = 2 * (PAD + Style.SIZE.row)
local ICON = 24 -- a row's icon
local CHEVRON = 16
local LABEL_OPEN = 0 -- the room over a label that opens its list: nothing is over it to stand apart from, and
-- it stands level with the top of the panel beside it
local LABEL_ROOM, LABEL_X = 20, 8 -- a label's room above its words (it belongs to the run under it: 20 over, 4 under); its words from the rows' left edge (the icons' line)
local EDGE = 12 -- a row's value from its right edge; a label's own right-hand words too
local RULE_IN = 10 -- a row's hairline in from its container's sides
-- A list's rows may carry columns (the player, 2026-12-11: a compare's rows are its things, one cursor,
-- cross goes in; never a table above a list repeating it): an entry's `cells` (words, one a column)
-- under a label's `cols` (the columns' titles: a title's words, or { text, left = true } for a column
-- of words, which reads from its left; a column of numbers reads from its right), and its `facts`, the
-- same values in words. A run of such rows (from the first with cells, or a label, through the last
-- with cells before the next label) is a grid only while every name in it stands on one line beside
-- the columns: values are then the point and the names short. Each column is its widest title or
-- cell, CELL_GAP apart, ending at the rows' values' edge, the titles over them on the label's line (on
-- a line of their own under the label's words when they do not fit beside them). Where a name would
-- wrap, the run is rows of named things instead: each row's facts on the line under its name (before
-- its own detail), no grid and no titles (the player, 2026-12-11: names wrapping in a narrow table
-- look bad). A cell with no value shows Style.UNKNOWN.
local CELL_GAP = 12
local function faces() return "row", "caption" end
local function fill(owner, layer, sub)
	local t = owner:CreateTexture(nil, layer, nil, sub)
	t:SetColorTexture(1, 1, 1, 1)
	return t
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
local charging = K.charging
local chargeDriver = K.chargeDriver or CreateFrame("Frame")
K.chargeDriver = chargeDriver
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
				local line = lampLines(owner)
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
local function makeLabel(content)
	local l = WC.ChildFrame("Frame", content, true)
	l:SetHeight(16)
	l.text = l:CreateFontString(nil, "OVERLAY", Style.FONT.caps)
	l.text:SetPoint("LEFT", 0, 0)
	l.text:SetJustifyH("LEFT")
	l.right = l:CreateFontString(nil, "OVERLAY", Style.FONT.caption) -- right-hand words are Small everywhere (money excepted)
	l.right:SetPoint("RIGHT", 0, 0)
	l.right:SetJustifyH("RIGHT")
	l.vine = WC.ChildFrame("Frame", l, true)
	l.vine:SetHeight(16)
	Style.VineLine(l.vine, "Thin", false, true, true)
	l.rule = Style.Hairline(l, "ARTWORK", 6)
	l.rule:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.48)
	l.rule:Hide()
	return l
end

-- A thing with a state (an errand, the player, 2026-12-09: its distance re-wrapped its name as they
-- walked): a list entry's `state` = { words, tone, count, away } makes its row a state row. Line 1 its
-- name (the row face, up to two lines), a progress column at its right (count, "3/20"; blank when it
-- counts nothing); line 2 one caption line, the state's words at the left in its tone's colour and the
-- distance at the right (away: "1,204 yd", "…" until first measured, blank where none can be). Both
-- columns are fixed widths measured once ("999/999", "99,999 yd"), so the row's height is its name's
-- alone: a state or a distance changing never re-lays the list. A plan's slab keeps its next stop's
-- distance (slab.away) in the same fixed column. Tones: normal (caption parchment), gold (Style.GOLD:
-- what it does now), amber (Style.AMBER: blocked), grey (WoW's disabled colour: waiting on another
-- step, done). A state row is never dim (row:SetDim is the page's: a state row's page never sets it).
Style.AMBER = { 1, 0.66, 0.26 }
Style.StateRow = { TONE = { normal = Style.CAPTION, gold = Style.GOLD, amber = Style.AMBER,
	good = Style.TONE.good, bad = Style.TONE.bad, dim = Style.CAPTION,
	sage = Style.SAGE_TEXT, active = Style.AMBER_TEXT } }
local stateSizes
-- the columns' widths and the caption line's height, measured once
function Style.StateRow.Sizes()
	if stateSizes then return stateSizes end
	K.stateProbe = K.stateProbe or { CreateFrame("Frame") }
	local probe = K.stateProbe
	probe.row = probe.row or probe[1]:CreateFontString(nil, "OVERLAY", Style.FONT.row)
	probe.cap = probe.cap or probe[1]:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
	local row, cap = probe.row, probe.cap
	row:SetText("999/999")
	cap:SetText(Style.YARD_SAMPLE)
	stateSizes = { count = math.ceil(row:GetStringWidth()) + 10, away = math.ceil(cap:GetStringWidth()) + 2,
		line = math.ceil(cap:GetStringHeight()) }
	return stateSizes
end
-- a state's words coloured by its tone (grey: the disabled colour)
function Style.StateRow.Paint(fs, tone, gr, gg, gb)
	local c = Style.StateRow.TONE[tone]
	if c then fs:SetTextColor(c[1], c[2], c[3], c[4] or 1) else fs:SetTextColor(gr, gg, gb, 1) end
end
-- a state's words in its tone, as text (a panel's line, the tracker's)
function Style.StateRow.Coloured(words, tone)
	local c = Style.StateRow.TONE[tone]
	if tone == "normal" or not words or words == "" then return words or "" end
	if not c then return Style.GREY .. words .. "|r" end
	return ("|cff%02x%02x%02x%s|r"):format(math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), words)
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
local FIELD_ARROW = 12 -- a stepped cell's arrow left and right of it, 3 from its side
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
	c:SetScript("OnMouseWheel", function(_, dir) if c.onWheel then c.onWheel(dir) end end)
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
		c:SetScript("OnMouseWheel", function(_, dir) if f.onWheel then f.onWheel(i, dir) end end)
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
local SLOT, SLOT_GAP, SLOT_PAD, SLOTS_A_LINE = 36, 5, 6, 7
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
		for i, c in ipairs(self.cells) do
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
			c.icon:SetShown(it and it.icon ~= nil or false)
			c.count:SetText(it and it.count and it.count > 1 and tostring(it.count) or "")
			light(c, i, over == c)
			c:Show()
		end
		for i = #items + 1, #self.cells do self.cells[i]:Hide() end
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
		self.view = math.max(1, (word:GetTop() or 0) - (row:GetBottom() or 0) - PAD)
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

-- A stop's joint, wherever a route is drawn (a plan's vine, its map, a plan's slab): Blizzard's
-- talent node ring in the window's bronze, its number inside on the stone, no disc behind it; gold
-- for the stop headed to, ticked in bronze when done. Style.Joint(parent) -> joint;
-- joint:Set(anchor, x, y, n, state, size): its middle x, y from anchor's top left; state "done",
-- "next" or nil (to come); size nil for the full joint (Style.JOINT), else a bead that wide, with no
-- number: done filled bronze, to come a dim ring. Ring and number stand on whole pixels, the number
-- in a box the ring's width (a number placed by its own middle sat off the ring's, the player,
-- 2026-12-05). joint:Hide().
Style.JOINT = 24
function Style.Joint(parent)
	local j = { ring = parent:CreateTexture(nil, "OVERLAY", nil, 1), num = Style.Font(parent, Style.FONT.caption),
		tick = parent:CreateTexture(nil, "OVERLAY", nil, 2), dot = parent:CreateTexture(nil, "OVERLAY", nil, 1) }
	j.tick:SetAtlas("common-icon-checkmark")
	j.tick:SetDesaturated(true)
	j.tick:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3])
	j.num:SetJustifyH("CENTER")
	j.num:SetWordWrap(false)
	j.dot:SetColorTexture(1, 1, 1, 1)
	function j:Set(anchor, x, y, n, state, size)
		local p = Style.Pixel(anchor)
		local function snap(v) return math.floor(v / p + 0.5) * p end
		local full = size == nil
		local lit, done = state == "next", state == "done"
		local w = snap(full and Style.JOINT or size)
		x, y = snap(x), snap(y)
		self.ring:ClearAllPoints()
		self.ring:SetPoint("CENTER", anchor, "TOPLEFT", x, y)
		self.ring:SetSize(w, w)
		self.ring:SetAtlas(lit and "talents-node-circle-yellow" or "talents-node-circle-gray")
		self.ring:SetDesaturated(not lit)
		local c = lit and { 1, 1, 1 } or done and Style.BRONZE_LIT or Style.BRONZE
		self.ring:SetVertexColor(c[1], c[2], c[3], (full or done) and 1 or 0.75)
		self.ring:Show()
		-- a done bead is filled: at its size a ring alone reads as one to come
		self.dot:ClearAllPoints()
		self.dot:SetPoint("CENTER", anchor, "TOPLEFT", x, y)
		self.dot:SetSize(snap(w * 0.4), snap(w * 0.4))
		self.dot:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 1)
		self.dot:SetShown(done and not full)
		self.num:ClearAllPoints()
		self.num:SetPoint("CENTER", anchor, "TOPLEFT", x, y + Style.Line(Style.SIZE.caption))
		self.num:SetWidth(w)
		self.num:SetText(tostring(n or ""))
		local nc = lit and Style.GOLD or Style.PARCHMENT
		self.num:SetTextColor(nc[1], nc[2], nc[3])
		self.num:SetShown(full and not done)
		self.tick:ClearAllPoints()
		self.tick:SetPoint("CENTER", anchor, "TOPLEFT", x, y)
		self.tick:SetSize(snap(14), snap(14))
		self.tick:SetShown(full and done)
	end
	function j:Hide()
		self.ring:Hide() self.num:Hide() self.tick:Hide() self.dot:Hide()
	end
	return j
end

-- A row as a slab (row:SetSlab, below): a plan on the Errands tab's front. SLAB tall, its name in
-- the title face, its count at the top right, and along its foot its route small: the stops as
-- joints on a bronze wire SLAB_PITCH apart, then what comes next at the right. A route too long for
-- the wire's room keeps the room: its stops draw closer and, under SLAB_BEADS apart, as beads, the
-- stop headed to alone a whole numbered joint.
local SLAB, SLAB_X, SLAB_PITCH, SLAB_BEADS = 76, 16, 44, 30
local SLAB_CLOSE = 7 -- beads at their closest: the least a bead (4) and its gap
Style.SLAB = SLAB

-- WoW's disabled text colour (GRAY_FONT_COLOR), fallback Style.DIM outside the game
local function disabledColor()
	local g = GRAY_FONT_COLOR
	if g and g.r then return g.r, g.g, g.b end
	return Style.DIM[1], Style.DIM[2], Style.DIM[3]
end
-- inline coin icons in a row's words (Style.Money) dimmed to the disabled colour's strength;
-- restored verbatim when the row is no longer dim
local function dimCoins(text, gr, gg, gb)
	if not text or not text:find("|TInterface\\MoneyFrame\\UI-", 1, true) then return text end
	local r, g, b = math.floor(gr * 255 + 0.5), math.floor(gg * 255 + 0.5), math.floor(gb * 255 + 0.5)
	return (text:gsub("(|TInterface\\MoneyFrame\\UI%-%a+Icon:%d+:%d+:%-?%d+:%-?%d+)|t",
		("%%1:64:64:0:64:0:64:%d:%d:%d|t"):format(r, g, b)))
end
local DIM_ALPHA = 0.45
Style.DIM_ALPHA = DIM_ALPHA
local RULE_ALPHA, RULE_DIM_ALPHA = 0.14, 0.08
local BAR_ALPHA, BAR_DIM_ALPHA = 0.28, 0.12
-- Shared dim look for any Style.Icon texture: desaturated and dimmed with its hairline greyed in
-- GRAY_FONT_COLOR (used by Style.List's applyRowDim and Style.HeadIndicators).
function Style.IconDim(tex, dim, tint)
	if not tex then return end
	local gr, gg, gb = disabledColor()
	if dim then
		tex:SetDesaturated(true)
		tex:SetVertexColor(1, 1, 1, 1)
		Style.IconAlpha(tex, DIM_ALPHA)
		if tex.line then tex.line:Colour(gr, gg, gb, DIM_ALPHA) end
		if tex.rimArt then for _, t in ipairs(tex.rimArt) do t:SetDesaturated(true) end end
	else
		tex:SetDesaturated(tint ~= nil)
		local c = tint or { 1, 1, 1, 1 }
		tex:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
		Style.IconAlpha(tex, 1)
		if tex.line then tex.line:Colour(ICON_LINE[1], ICON_LINE[2], ICON_LINE[3], ICON_LINE[4]) end
		if tex.rimArt then for _, t in ipairs(tex.rimArt) do t:SetDesaturated(false) end end
	end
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
	K.registered, K.bars = K.registered or {}, K.bars or {}
	local registered, bars = K.registered, K.bars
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
	function Style.RemoveHeadIndicator(key)
		for i = #registered, 1, -1 do
			if registered[i].key == key then table.remove(registered, i) end
		end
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
			for i = n + 1, #slots do
				Style.Icon(head, slots[i])
				if slots[i].lit then slots[i].lit:SetShown(false) end
				slots[i].mark:Hide()
			end
			for i = n + 1, #self.items do self.items[i] = nil end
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
-- One function applying and removing the whole-row disabled state across every element a Style.List
-- row holds: icon (and its rim/line), name, detail, right-hand value, inline coins, money/number
-- fields, slots, search field, slab, chevron, lamp, hairline, band, bar, mark, and mouse inertness.
local function applyRowDim(row)
	local dim = row.dim and true or false
	local gr, gg, gb = disabledColor()
	local on = not dim and row.chosen
	local held = not dim and row.held or nil
	local away = held == "spent" or held == "waiting" -- the press sent: the lamp off, the name quiet
	local open = row.open == true
	local aside = row.entry and row.entry.weight == "aside"
	Style.Inert(row, row.wantInert or dim)
	-- a field under the cursor is lit by its own rim (Style.Field), its word bright; a row by the lamp
	local cells = row.number and row.number:IsShown() or row.money and row.money:IsShown() or row.slots and row.slots:IsShown()
	row.lamp:SetShown(on and not row.isField and not cells and not away and not row.leadAction)
	row.lamp:Wash(held ~= "full")
	-- row fill and lines: hairline, alternating band, share bar, left mark
	if dim then
		row.rule:SetVertexColor(gr, gg, gb, RULE_DIM_ALPHA)
		row.band:SetAlpha(DIM_ALPHA)
		if row.barShare then row.bar:SetVertexColor(gr, gg, gb, BAR_DIM_ALPHA) end
		if row.markColour then row.mark:SetVertexColor(gr, gg, gb, DIM_ALPHA) end
	else
		row.rule:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], open and 0.22 or RULE_ALPHA)
		row.band:SetAlpha(1)
		if row.barShare then
			local c = row.barColour or Style.VOLUME
			row.bar:SetVertexColor(c[1], c[2], c[3], BAR_ALPHA)
		end
		if row.markColour then
			local c = row.markColour
			row.mark:SetVertexColor(c[1], c[2], c[3], open and 0.92 or 1)
		end
	end
	-- icon: desaturated and dimmed (with its line or bark rim)
	Style.IconDim(row.icon, dim, row.iconTint)
	-- name, detail, right-hand value, and inline coin icons
	if dim then
		local tName = dimCoins(row.rawName or row.text:GetText() or "", gr, gg, gb)
		local tDetail = dimCoins(row.rawDetail or row.detail:GetText() or "", gr, gg, gb)
		local tRight = dimCoins(row.rawRight or row.right:GetText() or "", gr, gg, gb)
		if tName ~= row.rawName then row.text:SetText(tName) row.coinsDimmed = true end
		if tDetail ~= row.rawDetail then row.detail:SetText(tDetail) row.coinsDimmed = true end
		if tRight ~= row.rawRight then row.right:SetText(tRight) row.coinsDimmed = true end
		row.text:SetTextColor(gr, gg, gb, 1)
		row.detail:SetTextColor(gr, gg, gb, 0.8)
		row.right:SetTextColor(gr, gg, gb, 1)
		row.right:SetAlpha(1)
	else
		if row.coinsDimmed then
			row.coinsDimmed = nil
			if row.rawName ~= nil then row.text:SetText(row.rawName) end
			if row.rawDetail ~= nil then row.detail:SetText(row.rawDetail) end
			if row.rawRight ~= nil then row.right:SetText(row.rawRight) end
		end
		local c
		if open then
			if row.leadAction then
				c = (row.entry and row.entry.weight == "lead" or on) and Style.PANEL_INK.title or Style.PANEL_INK.paper
			elseif row.isField then
				c = (row.hint and not on) and Style.FIELD_HINT or Style.PANEL_INK.paper
			elseif on then
				c = Style.PANEL_INK.title
			elseif aside then
				c = Style.PANEL_INK.body
			else
				c = Style.PANEL_INK.paper
			end
		else
			c = row.isField and ((row.hint and not on) and Style.FIELD_HINT or Style.PARCHMENT)
				or (row.slab and not on) and Style.NAME or on and Style.GOLD or Style.PARCHMENT
		end
		if held == "full" or held == "landed" then c = Style.CHARGE_WHITE end
		row.text:SetTextColor(c[1], c[2], c[3], away and 0.55 or 1)
		local dc = open and (aside and Style.PANEL_INK.mute or Style.PANEL_INK.body) or Style.CAPTION
		row.detail:SetTextColor(dc[1], dc[2], dc[3], dc[4] or 1)
		local rc = open and (aside and Style.PANEL_INK.mute or Style.PANEL_INK.paper) or Style.PARCHMENT
		row.right:SetTextColor(rc[1], rc[2], rc[3], 1)
		row.right:SetAlpha(away and 0.55 or 1)
	end
	if row.leadBtn and row.leadBtn:IsShown() then
		row.leadBtn:SetEnabled(not dim)
		row.leadBtn:SetLit(not dim)
	end
	-- a state row's columns (Style.StateRow): its count in parchment, its words in their tone, its distance
	if row.activeWash then
		local showWash = not dim and row.state and row.state.active == true or false
		if open then
			row.activeWash:SetColorTexture(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.085)
		end
		row.activeWash:SetShown(showWash)
	end
	if row.state and row.stateWords then
		if dim then
			for _, fs in ipairs({ row.count, row.stateWords, row.distance }) do fs:SetTextColor(gr, gg, gb, 1) end
		elseif open and row.state.rightStatus then
			local st = row.state
			if st.active then
				local tc = Style.PANEL_INK.title
				row.text:SetTextColor(tc[1], tc[2], tc[3], 1)
			end
			local tagC = st.active and Style.BRONZE_LIT
				or (st.tone == "sage" or st.tone == "good") and Style.PANEL_INK.good
				or st.tone == "bad" and Style.TONE.bad
				or st.tone == "amber" and Style.AMBER_TEXT
				or Style.PANEL_INK.mute
			row.count:SetTextColor(tagC[1], tagC[2], tagC[3], 1)
			row.stateWords:SetTextColor(tagC[1], tagC[2], tagC[3], 1)
			row.distance:SetTextColor(Style.PANEL_INK.mute[1], Style.PANEL_INK.mute[2], Style.PANEL_INK.mute[3], 1)
		else
			if row.state.rightStatus then
				local cc = row.state.active and Style.PARCHMENT or Style.CAPTION
				row.count:SetTextColor(cc[1], cc[2], cc[3], cc[4] or 1)
			else
				row.count:SetTextColor(Style.PARCHMENT[1], Style.PARCHMENT[2], Style.PARCHMENT[3], away and 0.55 or 1)
			end
			Style.StateRow.Paint(row.stateWords, row.state.tone, gr, gg, gb)
			row.distance:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
		end
	end
	if row.spine and not dim then
		local active = row.spine.state == "running" or row.spine.state == "active" or row.spine.state == "next"
		local done = row.spine.state == "done"
		if open then
			local tc = (on or active) and Style.PANEL_INK.title or (aside and Style.PANEL_INK.body or Style.PANEL_INK.paper)
			row.text:SetTextColor(tc[1], tc[2], tc[3], 1)
			local rc = active and Style.BRONZE_LIT or done and Style.PANEL_INK.good or Style.PANEL_INK.mute
			row.right:SetTextColor(rc[1], rc[2], rc[3], 1)
		else
			local tc = on and Style.GOLD or active and Style.BRONZE_LIT or Style.PARCHMENT
			row.text:SetTextColor(tc[1], tc[2], tc[3], 1)
			local rc = active and Style.BRONZE_LIT or Style.CAPTION
			row.right:SetTextColor(rc[1], rc[2], rc[3], rc[4] or 1)
		end
	end
	if row.body and row.body:IsShown() then
		if dim then
			row.body:SetTextColor(gr, gg, gb, 0.8)
		elseif open then
			local bc = aside and Style.PANEL_INK.mute or Style.PANEL_INK.body
			row.body:SetTextColor(bc[1], bc[2], bc[3], 1)
		else
			local quiet = (row.state and row.state.tone == "dim") or (row.spine and row.spine.state == "queued")
			local bc = quiet and Style.CAPTION or Style.PARCHMENT
			row.body:SetTextColor(bc[1], bc[2], bc[3], bc[4] or 1)
		end
	end
	-- chevron
	if dim then
		row.chevron:SetDesaturated(true)
		row.chevron:SetVertexColor(gr, gg, gb, DIM_ALPHA)
	else
		row.chevron:SetDesaturated(false)
		row.chevron:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 1)
	end
	-- field (text / search box)
	if row.field then
		row.field:Lit(on and row.isField)
		row.field:SetDim(dim)
	end
	-- number field
	if row.number then
		Style.Inert(row.number, dim or not (row.number.onClick or row.number.onWheel))
		if dim then
			row.number:SetStepped(false, true)
			row.number.n:SetTextColor(gr, gg, gb, 1)
			row.number.back:SetAlpha(0.5)
			for _, t in ipairs(row.number.rimArt) do
				t:SetDesaturated(true)
				t:SetVertexColor(gr, gg, gb, DIM_ALPHA)
			end
		else
			row.number.back:SetAlpha(1)
			for _, t in ipairs(row.number.rimArt) do t:SetDesaturated(false) end
			row.number:SetStepped(on and row.number:IsShown(), true)
		end
	end
	-- money field (numbers, coin icons, cell fill and rim)
	if row.money then
		for i, cell in ipairs(row.money.cells) do
			Style.Inert(cell, dim or not (row.money.onCell or row.money.onWheel))
			if dim then
				cell:SetStepped(false, false)
				cell.n:SetTextColor(gr, gg, gb, 1)
				cell.back:SetAlpha(0.5)
				if cell.icon then
					cell.icon:SetDesaturated(true)
					cell.icon:SetVertexColor(gr, gg, gb, DIM_ALPHA)
				end
				for _, t in ipairs(cell.rimArt) do
					t:SetDesaturated(true)
					t:SetVertexColor(gr, gg, gb, DIM_ALPHA)
				end
			else
				cell.back:SetAlpha(1)
				if cell.icon then
					cell.icon:SetDesaturated(false)
					cell.icon:SetVertexColor(1, 1, 1, 1)
				end
				for _, t in ipairs(cell.rimArt) do t:SetDesaturated(false) end
				cell:SetStepped(i == row.moneyActive, false)
			end
		end
	end
	-- slot grid
	if row.slots then
		row.slots:SetAlpha(dim and DIM_ALPHA or 1)
		row.slots:Paint(dim)
	end
	-- slab (stone fill, border sides, next text, route wires)
	if row.slab and row.slabArt then
		local art = row.slabArt
		if dim then
			art.stone:SetVertexColor(0.5, 0.5, 0.5)
			art.next:SetTextColor(gr, gg, gb, 0.8)
			art.away:SetTextColor(gr, gg, gb, 0.8)
			for _, t in ipairs(art.sides) do t:SetVertexColor(gr, gg, gb, 0.3) end
			for _, w in pairs(art.wires) do w:SetVertexColor(gr, gg, gb, DIM_ALPHA) end
		else
			art.stone:SetVertexColor(0.9, 0.9, 0.9)
			art.next:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
			art.away:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
			for _, t in ipairs(art.sides) do t:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], on and 1 or 0.55) end
			for _, w in pairs(art.wires) do w:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.9) end
		end
	end
end

-- A row's identity in its list (Style.Ident): its key the first time the key comes, then key.."#2",
-- key.."#3"... A key says what a row shows, and one thing stands in two places of a list (an item a
-- creature drops and is skinned for: both rows lit, the player's screenshot of 2026-12-10), so the
-- cursor, the lamp, a hold, a click and a level's kept cursor match the identity, never the key. The
-- first is the key itself: a cursor asked by key (place.cursor, a link) lands on the thing's first
-- row, and a row keeps its identity through a redraw while the rows above it do. An entry with no
-- key has none (a fact, never a stop). Identities belong to positions in a published list.
-- Compute only through the furthest request, even when a row occurs in several lists.
local identified = setmetatable({}, { __mode = "k" })
local function identities(entries, i, want)
	local s = identified[entries]
	if not (s and s.n == #entries) then
		s = { n = #entries, upto = 0, count = {}, taken = {} }
		identified[entries] = s
	end
	local count, taken = s.count, s.taken
	if taken[want] then return s end
	for j = s.upto + 1, math.min(i, s.n) do
		s.upto = j
		local key = entries[j].key
		if key ~= nil then
			local c = (count[key] or 0) + 1
			local ident = c == 1 and key or (key .. "#" .. c)
			while taken[ident] do
				c = c + 1
				ident = key .. "#" .. c
			end
			count[key], taken[ident], s[j] = c, j, ident
			if ident == want then break end
		end
	end
	return s
end
function Style.Ident(entries, i)
	return identities(entries, i)[i]
end

function Style.List(content, onChoose, onOpen, onMenu)
	local list = { rows = {}, painted = {}, pool = {}, tops = {}, labelTops = {}, runs = {} }
	-- One cursor (the Counter tab's critique, 2026-12-04: a cancel then a cross cancelled another
	-- auction): what is chosen survives by position. list:Pick(entries, ident, usable) -> the index of
	-- the entry whose identity is ident while usable(i) holds (usable nil: every row), else the nearest
	-- usable row to its position (or the chosen one's last position when it left), nil when no
	-- row is usable. The page is one stop for Blizzard's pointer (the tool page holds it there), so
	-- the row lit is the only cursor and every press reads it.
	-- list:Keep(entries, ident, usable) -> the index of the entry whose identity is ident while
	-- usable(i) holds, else nil: the mouse's selection, which is the thing clicked or nothing, never
	-- passed on.
	-- Identity and reverse lookup grow together during sliced layout. Even a jump
	-- to the end of a laid catalogue needs no search through its rows.
	-- list:Reset() forgets the position: a new place starts at its first usable row.
	function list:Find(entries, ident)
		if ident ~= nil then return identities(entries, #entries, ident).taken[ident] end
	end
	function list:Pick(entries, ident, usable)
		local n = #entries
		if n == 0 then return nil end
		local function ok(i) return i >= 1 and i <= n and (not usable or usable(i)) end
		local function nearest(from)
			from = math.max(1, math.min(n, from))
			if ok(from) then return from end
			for d = 1, n do
				if ok(from + d) then return from + d end
				if ok(from - d) then return from - d end
			end
		end
		local at = ident ~= nil and self:Find(entries, ident)
		if at then
			at = ok(at) and at or nearest(at)
		else
			at = nearest(self.pickAt or 1)
		end
		if at then self.pickAt = at end
		return at
	end
	function list:Keep(entries, ident, usable)
		local at = ident ~= nil and self:Find(entries, ident)
		if not at or (usable and not usable(at)) then return nil end
		self.pickAt = at
		return at
	end
	function list:Reset()
		self.pickAt = nil
	end
	-- the probes: a row's words measured at a width with no row made for them (one font string a
	-- face, shown at no alpha: a hidden one's wrapped height is not one to trust)
	local probe = {}
	for _, face in ipairs({ "row", "caption", "caps", "bodySmall" }) do
		local fs = content:CreateFontString(nil, "OVERLAY", Style.FONT[face])
		fs:SetAlpha(0)
		fs:SetPoint("TOPLEFT")
		if face == "bodySmall" and fs.SetSpacing then fs:SetSpacing(Style.LINE_SPACING) end
		probe[face] = fs
	end
	for _, size in ipairs({ 11, 12, 13, 14 }) do
		local fs = content:CreateFontString(nil, "OVERLAY", Style.PanelFont(size))
		fs:SetAlpha(0)
		fs:SetPoint("TOPLEFT")
		if size == 12 and fs.SetSpacing then fs:SetSpacing(Style.LINE_SPACING) end
		probe["p" .. size] = fs
	end
	local function high(face, text, w, lines)
		local fs = probe[face]
		fs:SetMaxLines(lines)
		fs:SetWidth(w)
		fs:SetText(text)
		return fs:GetStringHeight()
	end
	local function wide(face, text)
		local fs = probe[face]
		fs:SetMaxLines(1)
		fs:SetWidth(0)
		fs:SetText(text)
		return fs:GetStringWidth()
	end
	list.wide = wide
	-- a row made for the pool (the rows in view take one each)
	local function makeRow()
		-- the cursor is told once, at the paint that made it
		local row = WC.ChildFrame("Button", content, true)
		row.face = WC.ChildFrame("Frame", row, true)
		list.added = true
		-- the hairline under it, inside its container (none under a run's last row: Lay); chosen,
		-- the lamp
		row.rule = Style.Hairline(row, "BACKGROUND", 3)
		row.rule:SetPoint("BOTTOMLEFT", RULE_IN, 0)
		row.rule:SetPoint("BOTTOMRIGHT", -RULE_IN, 0)
		row.rule:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.14)
		row.lamp = Style.Lamp(row)
		row.band = Style.Band(row)
		row.band:SetPoint("TOPLEFT", 1, 0) -- inside its container's side lines
		row.band:SetPoint("BOTTOMRIGHT", -1, 0)
		row.activeWash = row:CreateTexture(nil, "BACKGROUND", nil, 2)
		row.activeWash:SetColorTexture(0.84, 0.68, 0.36, 0.08)
		row.activeWash:SetPoint("TOPLEFT", 1, -1)
		row.activeWash:SetPoint("BOTTOMRIGHT", -1, 1)
		row.activeWash:Hide()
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
		row.text:SetPoint("TOPLEFT", INSET, -PAD + Style.Line(Style.SIZE.row))
		row.detail = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
		row.detail:SetJustifyH("LEFT")
		row.detail:SetMaxLines(2)
		row.right = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
		row.right:SetJustifyH("RIGHT")
		row.chevron = row.face:CreateTexture(nil, "OVERLAY")
		row.chevron:SetSize(CHEVRON, CHEVRON)
		row.chevron:SetPoint("RIGHT", -8, 0)
		row.chevron:SetAtlas("uitools-icon-chevron-right")
		row.chevron:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3])
		row.chevron:Hide()
		function row:SetLines(name, detail)
			self.rawName, self.rawDetail = name or "", detail or ""
			if self.dim then
				local gr, gg, gb = disabledColor()
				local tName, tDetail = dimCoins(self.rawName, gr, gg, gb), dimCoins(self.rawDetail, gr, gg, gb)
				if tName ~= self.rawName or tDetail ~= self.rawDetail then self.coinsDimmed = true end
				self.text:SetText(tName)
				self.detail:SetText(tDetail)
			else
				self.text:SetText(self.rawName)
				self.detail:SetText(self.rawDetail)
			end
		end
		-- an icon at the row's left (a texture path or file ID; an atlas name when atlas), the
		-- words moved right of it; nil takes it away
		function row:SetIcon(icon, atlas, size, tint)
			if icon and not self.icon then self.icon = self.face:CreateTexture(nil, "ARTWORK") end
			self.iconSize = size or ICON
			-- a mark of ours carries its own tint (Style.Mark: a quest under way's greyed "?")
			tint = tint or (atlas and select(2, Style.Mark(icon))) or nil
			self.iconTint = tint
			if self.icon then
				self.icon:ClearAllPoints()
				self.icon:SetPoint("CENTER", self.face, "LEFT", INSET - 4 + self.iconSize / 2, 0)
				Style.Icon(self.face, self.icon, icon, atlas, self.iconSize)
				self.iconKind = Style.IconKind(icon, atlas)
				self.icon:SetDesaturated(tint ~= nil)
				local c = tint or { 1, 1, 1, 1 }
				self.icon:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
			end
			self.iconed = icon ~= nil
		end
		-- a value at the row's right (a count, a sum); nil or "" none
		function row:SetRight(text)
			self.rawRight = text or ""
			if self.dim then
				local gr, gg, gb = disabledColor()
				local tRight = dimCoins(self.rawRight, gr, gg, gb)
				if tRight ~= self.rawRight then self.coinsDimmed = true end
				self.right:SetText(tRight)
			else
				self.right:SetText(self.rawRight)
			end
			self.right:SetShown(text ~= nil and text ~= "")
		end
		-- the row's value as a money field (Style.MoneyField) in place of its right word, while it is
		-- being set: money = { copper, active, onCell, onWheel }; nil the right word back
		function row:SetMoney(money)
			self.moneyActive = money and money.active or nil
			if not money then
				if self.money then self.money:Hide() end
				return
			end
			if not self.money then
				self.money = Style.MoneyField(self.face)
				self.money:SetPoint("RIGHT", -8, 0)
			end
			self.money.onCell, self.money.onWheel = money.onCell, money.onWheel
			self.money:Set(money.copper, money.active)
			self.money:Show()
			self.right:Hide()
		end
		-- The quantity field stays put as the stock text on its left changes.
		function row:SetNumber(number)
			if not number then
				if self.number then self.number:Hide() end
				return
			end
			if not self.number then self.number = Style.NumberField(self.face) end
			self.number.onClick, self.number.onWheel = number.onClick, number.onWheel
			self.number.n:SetText(number.text)
			self.number:ClearAllPoints()
			self.number:SetPoint("RIGHT", self.face, "RIGHT", -(EDGE + FIELD_ARROW + 3), 0)
			self.number:Show()
		end
		local function syncBody(self)
			local src = self.spine or self.state
			local text = src and src.body
			local hasBody = text ~= nil and text ~= ""
			if hasBody and not self.body then
				self.body = Style.Font(self.face, Style.FONT.bodySmall)
				if self.body.SetSpacing then self.body:SetSpacing(Style.LINE_SPACING) end
				self.body:SetWordWrap(true)
				self.body:SetMaxLines(0)
			end
			if self.body then
				self.body:SetText(hasBody and Style.Rich(text) or "")
				self.body:SetShown(hasBody)
			end
		end
		-- the row as a state row (Style.StateRow): state = { words, tone, count, away, body, active, rightStatus }; nil a plain row
		function row:SetState(state)
			self.state = state
			if state and not self.stateWords then
				self.count = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
				self.count:SetJustifyH("RIGHT")
				self.count:SetWordWrap(false)
				self.stateWords = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
				self.stateWords:SetJustifyH("LEFT")
				self.stateWords:SetWordWrap(false)
				self.distance = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
				self.distance:SetJustifyH("RIGHT")
				self.distance:SetWordWrap(false)
			end
			if self.stateWords then
				for _, fs in ipairs({ self.count, self.stateWords, self.distance }) do fs:SetShown(state ~= nil) end
			end
			syncBody(self)
			if not state then
				self:Paint()
				return
			end
			self.count:SetFontObject(state.rightStatus and Style.FONT.caption or Style.FONT.row)
			self.stateWords:SetJustifyH(state.rightStatus and "RIGHT" or "LEFT")
			self.count:SetText(state.count or "")
			self.stateWords:SetText(state.words or "")
			self.distance:SetText(state.away or "")
			self:Paint()
		end
		-- Vertical spine step row (Tandem-1 Atelier Spine): bronze spine connecting Joint status nodes
		-- with cleanly indented rich body prose and optional drill-in chevron.
		function row:SetSpine(spine)
			self.spine = spine
			if spine and not self.spineArt then
				local halo = self.face:CreateTexture(nil, "ARTWORK", nil, 1)
				halo:SetAtlas("communities-icon-notification")
				halo:SetDesaturated(true)
				halo:SetBlendMode("ADD")
				halo:Hide()
				self.spineArt = {
					joint = Style.Joint(self.face),
					topWire = Style.Hairline(self.face, "BACKGROUND", 2),
					botWire = Style.Hairline(self.face, "BACKGROUND", 2),
					halo = halo,
				}
			end
			local art = self.spineArt
			if not spine then
				if art then
					art.joint:Hide()
					art.topWire:Hide()
					art.botWire:Hide()
					art.halo:Hide()
				end
				syncBody(self)
				self.right:SetFontObject(self.slab and Style.FONT.caption or Style.FONT.row)
				self:Paint()
				return
			end
			self.right:SetFontObject(Style.FONT.caption)
			self.right:SetText(spine.right or "")
			self.right:SetShown(spine.right ~= nil and spine.right ~= "")
			syncBody(self)
			self:Paint()
		end
		-- Closing lead single-action CTA banner (Astra spec): title + detail on left, Style.Button on right.
		-- Button is visual-only (EnableMouse(false)) so the enclosing row owns click, hover and RowPressSurface.
		function row:SetLeadAction(action)
			self.leadAction = action
			if action and not self.leadBtn then
				local b = Style.Button(self.face)
				b:EnableMouse(false)
				local fs = b:GetFontString()
				if fs then fs:SetFontObject(Style.PanelFont(12)) end
				b:Hide()
				self.leadBtn = b
			end
			if self.leadBtn then
				if action then
					local label = action.buttonLabel or ""
					local fs = self.leadBtn:GetFontString()
					self.leadBtn:SetText(label)
					if fs then
						fs:SetFontObject(Style.PanelFont(12))
						fs:SetText(label)
						self.leadBtn:SetWidth(math.ceil(fs:GetStringWidth()) + 48)
					end
					self.leadBtn:SetLit(true)
					self.leadBtn:Show()
				else
					self.leadBtn:Hide()
				end
			end
			self:Paint()
		end
		function row:SetChevron(on) self.chevron:SetShown(on and not self.leadAction and true or false) end
		function row:SetBar(share, colour)
			self.barShare, self.barColour = share, colour
			if share then
				-- the chart's volume tone: a quantity is "how many", never the selection's bronze
				local c = colour or Style.VOLUME
				self.bar:SetVertexColor(c[1], c[2], c[3], BAR_ALPHA)
			end
			self.bar:SetShown(share ~= nil)
		end
		function row:SetMark(colour)
			self.markColour = colour
			if colour then self.mark:SetVertexColor(colour[1], colour[2], colour[3], 1) end
			self.mark:SetShown(colour ~= nil)
		end
		-- a box to type in several lines tall (a row's `area`: a mail's body), its words wrapping
		function row:SetArea(on)
			self.isArea = on and true or false
		end
		-- a box to type in: on true, or "search" (with the magnifier: Buying's find)
		function row:SetField(on)
			if on and not self.field then
				self.field = Style.Field(self)
			end
			if self.field then
				self.field:SetShown(on and true or false)
				self.field:SetLens(on == "search")
			end
			self.isField = on and true or false
			self.isSearch = on == "search"
		end
		-- the row's value as a grid of item slots (Style.SlotGrid) in place of its words: slots =
		-- { items = { { icon, count } or false, ... }, active (the slot lit while the row is chosen:
		-- chosen), onCell(i) a click on a slot }; nil none
		function row:SetSlots(slots, chosen)
			if not slots then
				if self.slots then self.slots:Hide() end
				return
			end
			if not self.slots then
				self.slots = Style.SlotGrid(self.face)
				self.slots:SetPoint("TOPLEFT", INSET - 4, -SLOT_PAD)
				self.slots:SetPoint("RIGHT", -INSET, 0)
			end
			self.slots.onCell, self.slots.token = slots.onCell, slots.token
			self.slots:Set(slots.items, chosen and slots.active or nil)
			self.slots:Show()
		end
		-- the row as a slab: slab = { stops = { each stop's state in order: "done", "next" (the one
		-- headed to) or false }, next = words for what comes next, away = its distance }, nil a plain row again
		function row:SetSlab(slab)
			if slab and not self.slabArt then
				local art = { joints = {}, wires = {}, sides = {} }
				art.stone = self:CreateTexture(nil, "BACKGROUND", nil, 0)
				art.stone:SetPoint("TOPLEFT", 1, -1)
				art.stone:SetPoint("BOTTOMRIGHT", -1, 1)
				Style.Stone(art.stone, "claude", 0.9)
				for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
					local t = fill(self, "BORDER")
					t:SetPoint(side[1])
					t:SetPoint(side[2])
					if i <= 2 then t:SetHeight(1) else t:SetWidth(1) end
					art.sides[i] = t
				end
				art.next = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
				art.next:SetJustifyH("RIGHT")
				art.next:SetWordWrap(false)
				-- the next stop's distance in Style.StateRow's fixed column: its yards changing as the
				-- player walks never move the words or the route beside it
				art.away = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
				art.away:SetJustifyH("RIGHT")
				art.away:SetWordWrap(false)
				art.away:SetPoint("BOTTOMRIGHT", -SLAB_X, 12)
				art.away:SetWidth(Style.StateRow.Sizes().away)
				art.next:SetPoint("BOTTOMRIGHT", -(SLAB_X + Style.StateRow.Sizes().away + 8), 12)
				self.slabArt = art
			end
			self.slab = slab
			local art = self.slabArt
			if not art then return end
			art.stone:SetShown(slab ~= nil)
			art.next:SetShown(slab ~= nil)
			art.away:SetShown(slab ~= nil)
			art.next:SetText(slab and slab.next or "")
			art.away:SetText(slab and slab.away or "")
			for _, t in ipairs(art.sides) do t:SetShown(slab ~= nil) end
			-- a slab's name is Body, as a row's (Title, it was "pretty big" for a card in a list: the
			-- player, 2026-12-05; Title is the band's alone)
			self.text:SetFontObject(Style.FONT.row)
			self.right:SetFontObject(slab and Style.FONT.caption or Style.FONT.row)
			if slab then self.rule:Hide() end
			if not slab then
				for _, j in ipairs(art.joints) do j:Hide() end
				-- pairs: the wires begin at the second joint (ipairs hid none, and a plan's wires stood
				-- under the words of the step that took its row: "Accept Field of", 2026-12-05)
				for _, w in pairs(art.wires) do w:Hide() end
			end
			self:Paint()
		end
		-- the slab's route along its foot, in the room `w` wide the row has (Lay)
		function row:LaySlab(w)
			local art, slab = self.slabArt, self.slab
			local n = #slab.stops
			-- the words of what comes next give way to the route: cut to what its beads at their
			-- closest leave (in a narrow slab long words ran over the joints: Small, 2026-12-05)
			art.next:SetWidth(0)
			local column = Style.StateRow.Sizes().away + 8
			local words = math.min(art.next:GetStringWidth(), math.max(40, w - 2 * SLAB_X - column - 24 - Style.JOINT - (n - 1) * SLAB_CLOSE))
			art.next:SetWidth(words)
			local room = w - 2 * SLAB_X - column - Style.JOINT - words - 24
			local pitch = n > 1 and math.min(SLAB_PITCH, room / (n - 1)) or 0
			local whole = pitch >= SLAB_BEADS or n == 1
			local bead = math.max(4, math.min(10, pitch - 3))
			local y = -(SLAB - 20) -- level with the words of what comes next
			local edge
			for k = 1, n do
				local j = art.joints[k]
				if not j then
					j = Style.Joint(self.face)
					art.joints[k] = j
				end
				local state = slab.stops[k] or nil
				local full = whole or state == "next"
				local size = full and Style.JOINT or bead
				local cx = SLAB_X + Style.JOINT / 2 + (k - 1) * pitch
				j:Set(self, cx, y, k, state, not full and bead or nil)
				-- the wire from the joint before to this one, never through either
				local wire = art.wires[k]
				if edge and cx - size / 2 > edge then
					if not wire then
						wire = fill(self.face, "ARTWORK")
						wire:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.9)
						art.wires[k] = wire
					end
					wire:ClearAllPoints()
					wire:SetPoint("LEFT", self, "TOPLEFT", edge, y)
					wire:SetSize(cx - size / 2 - edge, 2)
					wire:Show()
				elseif wire then
					wire:Hide()
				end
				edge = cx + size / 2
			end
			for k = n + 1, #art.joints do art.joints[k]:Hide() end
			for k, wire in pairs(art.wires) do if k > n then wire:Hide() end end
		end
		function row:SetDim(on)
			self.dim = on and true or false
			self:Paint()
		end
		function row:SetHint(on)
			on = on and true or false
			if self.hint == on then return end
			self.hint = on
			self:Paint()
		end
		function row:SetChosen(on)
			on = on and true or false
			if self.chosen == on then return end
			self.chosen = on
			self:Paint()
		end
		-- the hold on this row, its answer awaited or come (Style.Charge; the tool page's one hold)
		function row:SetHold(hold, wait, landedAt)
			if not (hold or wait or landedAt or self.charge) then return end
			self.charge = self.charge or Style.Charge(self, function(state)
				self.held = state
				self:Paint()
			end)
			self.charge:Set(hold, wait, landedAt)
		end
		function row:Paint() applyRowDim(self) end
		Style.RowPressed(row)
		-- with the mouse: the faint hover (Style.RowHover); the lamp is the selection's (the caller's
		-- SetChosen), lit while the pointer is on it or anywhere else
		Style.RowHover(row)
		function row:SetInert(on)
			self.wantInert = on and true or false
			Style.Inert(self, self.wantInert or self.dim)
		end
		row:SetChosen(false)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		local function forget(b) b.press, b.lastPress = nil, nil end
		local function context()
			if list.clickContext then return list.clickContext() end
			return content
		end
		local function placeId(d)
			if not d then return nil end
			if type(d.place) == "table" and d.place.id ~= nil then return d.place.id end
			return d.place
		end
		row:SetScript("OnMouseDown", function(b, button)
			forget(b)
			local item = b.entry
			if not WC.Mouse() or not item or item ~= list.entries[b.at] then return end
			local dest = item.dest
			local p = { ident = b.ident, token = item.mouseToken, to = dest and dest.to, place = placeId(dest) }
			if item.action then p.terms = WC.Row.Terms(item, item.action, b.ident) end
			p.page, p.subject = context()
			p.item, p.key, p.button, p.tip, p.kind = item, item.key, button, item.tip, item.kind
			b.press = p
		end)
		row:HookScript("OnHide", forget)
		row:HookScript("OnLeave", forget)
		local function release(b, button, double)
			local p, item = double and (b.press or b.lastPress) or b.press, b.entry
			if double then forget(b) else b.press, b.lastPress = nil, p end
			if not p or button ~= p.button or not WC.Mouse() or not b:IsVisible() or not item
				or (not double and item ~= p.item) or item ~= list.entries[b.at] or item.key ~= p.key
				or b.ident ~= p.ident or item.kind ~= p.kind or item.tip ~= p.tip then return end
			local page, subject = context()
			local dest = item.dest
			if page ~= p.page or subject ~= p.subject or p.token ~= item.mouseToken
				or p.to ~= (dest and dest.to) or p.place ~= placeId(dest) then return end
			if item.action or p.terms then
				if not item.action or not WC.Row.Same(p.terms, WC.Row.Terms(item, item.action, b.ident)) then return end
			end
			if button == "LeftButton" and WC.ChatLink and WC.ChatLink(item.tip) then return end
			if b.inert or b.dim then return end
			local action
			if button == "RightButton" then action = onMenu
			elseif double then action = list.onDouble
			elseif item.kind == "thing" then action = onChoose
			else action = onOpen end
			if action then action(item, b) end
		end
		row:SetScript("OnClick", release)
		row:SetScript("OnDoubleClick", function(b, button) release(b, button, true) end)
		list.rows[#list.rows + 1] = row
		return row
	end

	-- A live value reserves its sample's width beside the name. Longer values keep
	-- their own line below it. Use the same probe and gap for measurement and paint.
	local function valueBeside(right, sample, words)
		local vw = math.ceil(math.max(right ~= "" and wide("row", right) or 0, sample and wide("row", sample) or 0))
		if vw == 0 then return true, 0 end
		local rw = vw + INSET
		if rw <= words - rw then return true, rw end
		return false, 0
	end
	-- The slot owns both its height and the inputs that determine it. A second list
	-- may show the same entry at a different width, even in a different grid.
	local function measure(s, e)
		local open = list.open == true
		local insetX = open and (e.insetX or 0) or 0
		local w = math.max(20, list.width - 2 * insetX)
		if e.room then return e.room end
		if e.slab then return SLAB end
		if e.slots then return Style.SlotGridHeight(#e.slots.items, w - 2 * INSET + 4) + 2 * SLOT_PAD end
		-- a text area: always its lines tall, whatever it holds
		if e.area then return 2 * PAD + math.ceil(Style.AREA_LINES * Style.SIZE.row * 1.25) end
		if open and e.leadAction then
			local la = e.leadAction
			local btnLabel = la.buttonLabel or e.name or ""
			local titleStr = la.title or e.name or ""
			local detailStr = la.detail or e.detail or ""
			if s.isLeadAction and s.laW == w and s.laBtn == btnLabel and s.laTitle == titleStr and s.laDetail == detailStr then
				return s.measured
			end
			s.isLeadAction, s.laW, s.laBtn, s.laTitle, s.laDetail = true, w, btnLabel, titleStr, detailStr
			local bw = math.ceil(wide("p12", btnLabel)) + 48
			local avail = math.max(40, w - bw - 18)
			local titleH = math.ceil(high("p14", titleStr, avail, 2))
			local bottom = titleH
			if detailStr ~= "" then
				bottom = math.max(22, titleH + 6) + math.ceil(high("p12", Style.Rich(detailStr), avail, 0))
			end
			s.measured = math.max(28, bottom)
			return s.measured
		end
		if s.isLeadAction then s.isLeadAction = false; s.words = nil end
		if e.spine then
			local sp = e.spine
			local rightPad = open and (e.kind == "door" and list.tail or 10) or list.tail
			local leftX = open and 44 or 38
			local rightStr = sp.right or ""
			local rightW = rightStr ~= "" and (math.ceil(wide(open and "p11" or "caption", rightStr)) + (open and 10 or 12)) or 0
			local titleRoom = math.max(1, w - leftX - rightPad - rightW)
			local bodyW = math.max(1, w - leftX - rightPad)
			local bodyStr = sp.body or ""
			if s.isSpine and s.spineW == w and s.spineTail == rightPad and s.spineOpen == open and s.name == (e.name or "")
				and s.spineRight == rightStr and s.spineBody == bodyStr and s.spineLast == sp.last then return s.measured end
			s.isSpine, s.spineW, s.spineTail, s.spineOpen, s.name, s.spineRight, s.spineBody, s.spineLast =
				true, w, rightPad, open, e.name or "", rightStr, bodyStr, sp.last
			if open then
				local nameH = math.ceil(high("p13", e.name or "", titleRoom, 2))
				local bodyTop = math.max(29, 10 + nameH + 6)
				local lastY = bodyStr ~= "" and (bodyTop + math.ceil(high("p12", Style.Rich(bodyStr), bodyW, 0)) + 10) or (10 + nameH + 10)
				s.measured = math.max(36, lastY + 1)
				return s.measured
			end
			local h = 6 + high("row", e.name or "", titleRoom, 2)
			if bodyStr ~= "" then h = h + 6 + high("bodySmall", Style.Rich(bodyStr), bodyW, 0) end
			h = math.max(Style.JOINT + 8, h + (sp.last and 8 or 18))
			s.measured = math.floor(h + 0.5)
			return s.measured
		end
		if s.isSpine then s.isSpine = false; s.words = nil end
		local size = e.icon and (e.iconSize or ICON) or nil
		local state = e.state and true or false
		local rightStatus = e.state and e.state.rightStatus == true or false
		local stateWords = e.state and e.state.words or ""
		local stateCount = e.state and e.state.count or ""
		local stateAway = e.state and e.state.away or ""
		local bodyStr = e.state and e.state.body or ""
		local inline = list.inline or e.inline
		local right = not e.money and e.right or ""
		local name, detail = e.name or "", e.detail or ""
		local g = e.cells and s.cols
		if e.cells and not g and (e.facts or "") ~= "" then
			detail = detail ~= "" and (e.facts .. "\n" .. detail) or e.facts
		end
		if open and state and rightStatus then
			local leftX = size and (10 + size + 10) or 10
			local rightPad = e.kind == "door" and list.tail or 10
			local rightVal = stateCount ~= "" and stateCount or stateAway
			if s.openLedger and s.olW == w and s.olLeft == leftX and s.olPad == rightPad and s.name == name
				and s.stateWords == stateWords and s.stateCount == stateCount and s.stateAway == stateAway
				and s.bodyStr == bodyStr and s.size == size then return s.measured end
			s.openLedger, s.olW, s.olLeft, s.olPad = true, w, leftX, rightPad
			s.name, s.stateWords, s.stateCount, s.stateAway, s.bodyStr, s.size = name, stateWords, stateCount, stateAway, bodyStr, size
			local statW = stateWords ~= "" and math.ceil(wide("p11", stateWords)) or 0
			local countW = rightVal ~= "" and math.ceil(wide("p11", rightVal)) or 0
			local tagGap = (statW > 0 and countW > 0) and 10 or 0
			local rightTaken = (statW + countW + tagGap) > 0 and (statW + countW + tagGap + 10) or 0
			local titleRoom = math.max(1, w - leftX - rightPad - rightTaken)
			local bodyW = math.max(1, w - leftX - rightPad)
			local nameH = math.ceil(high("p13", name, titleRoom, 2))
			local bodyTop = math.max(29, 10 + nameH + 6)
			local lastY = bodyStr ~= "" and (bodyTop + math.ceil(high("p12", Style.Rich(bodyStr), bodyW, 0)) + 10) or (10 + nameH + 10)
			if stateAway ~= "" and stateCount ~= "" then lastY = lastY + 14 end
			s.measured = math.max(size and (size + 20) or 36, lastY + 1)
			return s.measured
		end
		if s.openLedger then s.openLedger = false; s.words = nil end
		local tail = list.tail + (e.field == "search" and 28 or 0)
		local leadPad = open and (size and (10 + size + 10) or 10) or (INSET + (size and size + 8 or 0))
		local words = math.max(1, w - leadPad - tail)
		local grid = g and g.width
		if s.words == words and s.size == size and s.minHeight == e.minHeight and s.grid == grid
			and s.state == state and s.rightStatus == rightStatus and s.bodyStr == bodyStr
			and s.stateWords == stateWords and s.stateCount == stateCount and s.stateAway == stateAway
			and s.inline == inline and s.open == open and s.weight == e.weight and s.name == name
			and s.detail == detail and s.right == right and s.sample == e.rightSample then return s.measured end
		s.words, s.size, s.minHeight, s.grid = words, size, e.minHeight, grid
		s.state, s.rightStatus, s.bodyStr = state, rightStatus, bodyStr
		s.stateWords, s.stateCount, s.stateAway = stateWords, stateCount, stateAway
		s.inline, s.open, s.weight, s.name = inline, open, e.weight, name
		s.detail, s.right, s.sample = detail, right, e.rightSample
		local nf, df = open and "p13" or "row", open and "p12" or "caption"
		local beside, rw = true, 0
		if state and rightStatus then
			local sw = stateWords ~= "" and (math.ceil(wide("caption", stateWords)) + 10) or 0
			local cw = stateCount ~= "" and (math.max(30, math.ceil(wide("caption", stateCount))) + 10) or 0
			rw = sw + cw
		elseif state then rw = Style.StateRow.Sizes().count
		elseif grid then rw = grid + CELL_GAP
		else beside, rw = valueBeside(right, e.rightSample, words) end
		local room = math.max(1, words - rw)
		local padY = open and 10 or PAD
		local h = 2 * padY
		if state and rightStatus then
			h = h + high(nf, name, room, 2)
			if bodyStr ~= "" then h = h + 4 + high("bodySmall", Style.Rich(bodyStr), words, 0) end
			if stateAway ~= "" and stateCount ~= "" then h = h + 4 + Style.StateRow.Sizes().line end
		elseif state then
			h = h + high(nf, name, room, 2) + GAP + Style.StateRow.Sizes().line
		elseif inline and not grid and detail ~= "" then
			local dw = math.min(math.ceil(wide(df, detail)), math.floor(room / 2))
			h = h + high(nf, name, math.max(1, room - dw - 10), 1)
		else
			h = h + high(nf, name, room, 2)
			if detail ~= "" then h = h + GAP + high(df, detail, room, 0) end
		end
		if not beside then
			h = h + GAP + math.max(high(nf, right, words, 2), e.rightSample and high(nf, e.rightSample, words, 2) or 0)
		end
		if size then h = math.max(h, size + 2 * padY) end
		s.measured = math.max(e.minHeight or 0, math.floor(h + 0.5))
		return s.measured
	end

	-- Every entry laid as numbers: its top and height (list.tops[i]), its label's (list.labelTops[i]),
	-- each run's container (list.runs); frames only for what is in view (list:View). entries: { name,
	-- detail, icon, atlas, iconSize, right, rightSample, money, chevron, field, area, slots, slab, inline, tip (its link: a
	-- shift-click puts it in the chat box the player has open), label (its words, or
	-- { text, big (a stop's name: the title face), right (words at its right end) }) }; fill(row, entry,
	-- i) sets a row's content as it is given entry i; chevrons: whether any row has a chevron (every
	-- row's value then keeps its column). Returns the y under what is laid.
	-- Measuring is a row's words set on a probe, and thousands of rows new to the list (a shelf, a
	-- search's matches) were 15 to 25 ms: a Lay lays what the view reaches, whatever it costs, and on
	-- within LAY_BUDGET, the rest as background work on the frames after (WC.Background; list.laid of
	-- #entries; list.onGrow(y) as each slice lands), top down, so nothing laid ever moves; what the
	-- cursor reaches is laid at once (list:Through). The view (list.at, list.h) is its maker's to give
	-- before a Lay. A list cut short of its view by the clock grew into the view on the frames after,
	-- and its page's scroll bar came then: every row laid re-wrapped narrower, and at a tight clock
	-- the bar came and went each frame (2026-12-09).
	local LAY_BUDGET = 3
	local layOn
	-- Measure a run once, including the names. A grid that cannot hold them
	-- on one line leaves its facts to the detail line under each name.
	local function columns(entries, i, width, tail)
		local first = entries[i]
		local titles = type(first.label) == "table" and first.label.cols or nil
		local g = { titles = titles, w = {}, off = {} }
		local function widen(j, text, face)
			g.w[j] = math.max(g.w[j] or 0, math.ceil(wide(face, text or "")))
		end
		local last, n = i - 1, titles and #titles or 0
		for k = i, #entries do
			local e = entries[k]
			if k > i and (e.label or not e.cells) then break end
			last = k
			if e.cells and not titles then
				for j in pairs(e.cells) do n = math.max(n, j) end
			end
		end
		g.left, g.names = {}, {}
		for j = 1, n do
			local t = titles and titles[j]
			g.names[j] = type(t) == "table" and t.text or t
			g.left[j] = type(t) == "table" and t.left == true
			widen(j, g.names[j], "caption")
			if type(t) == "table" and t.sample then widen(j, t.sample, "row") end
			for k = i, last do
				local cells = entries[k].cells
				if cells then widen(j, cells[j] or Style.UNKNOWN, "row") end
			end
		end
		g.width = 0
		for j = n, 1, -1 do
			g.off[j] = g.width + (j < n and CELL_GAP or 0)
			g.width = g.off[j] + g.w[j]
		end
		for k = i, last do
			local e = entries[k]
			if e.cells then
				local size = e.icon and (e.iconSize or ICON) or nil
				local room = width - INSET - (size and size + 8 or 0) - tail - g.width - CELL_GAP
				if wide(faces(e), e.name or "") > room then return end
			end
		end
		return g
	end
	-- An entry { room = h } is h of room between the rows, never a row or a stop (no key: a fact), where
	-- the page lays what is not rows in its order among them (a panel's facts and tables between its
	-- sections' rows: list.tops[i] says where)
	function list:Lay(entries, y, gap, indent, inline, fill, chevrons)
		indent = indent or 0
		local width = math.max(1, content:GetWidth() - indent)
		chevrons = chevrons and true or false
		self.fill = fill
		-- the same list again (a draw for the cursor's move): what is laid stands, each row's words
		-- checked as it is painted (a long list re-laid to the cursor at every move was 3 to 4 ms)
		if entries == self.entries and #entries == self.n and width == self.width and indent == self.indent
			and inline == self.inline and gap == self.gap and y == self.top and chevrons == self.chevrons then
			self:Through(nil, debugprofilestop() + LAY_BUDGET, (self.at or 0) + 2 * math.max(1, self.h or 0))
			self.lo = nil
			self:Paint()
			return self.y
		end
		self:Relay(entries, y, gap, indent, inline, width, chevrons)
		return self.y
	end
	-- every entry laid anew from the top, what the view reaches now
	function list:Relay(entries, y, gap, indent, inline, width, chevrons)
		self.entries, self.n, self.indent, self.inline, self.gap = entries, #entries, indent, inline, gap
		self.width = width
		self.chevrons = chevrons
		-- the values' edge from the list's right, for what else hangs from it (a page's facts)
		self.tail = chevrons and (8 + CHEVRON + 4) or EDGE
		wipe(self.labelTops)
		wipe(self.runs)
		self.laid, self.y, self.top, self.first = 0, y, y, nil
		-- now: what the view reaches (the rest on the frames after)
		self:Through(nil, debugprofilestop() + LAY_BUDGET, (self.at or 0) + 2 * math.max(1, self.h or 0))
		self.lo = nil
		self:Paint()
	end
	-- entries laid on through entry upto (nil: all), or until the clock passes stop, or past below
	-- (how far down the content)
	function list:Through(upto, stop, below)
		local entries = self.entries
		local n = #entries
		if self.laid >= n then return end
		local tops, width, tail, gap = self.tops, self.width, self.tail, self.gap
		local y = self.y
		local function close(i)
			local first = self.first
			if first then
				local a, z = tops[first], tops[i]
				self.runs[#self.runs + 1] = { y = a.y, h = a.y - z.y + z.h, last = i }
				self.first = nil
			end
		end
		local i = self.laid
		while i < n do
			if upto and i >= upto then break end
			if stop and -y >= (self.at or 0) + (self.h or 0) and debugprofilestop() > stop then break end
			if below and -y > below then break end
			i = i + 1
			local e = entries[i]
			local label = e.label
			-- a label, a field, a slab or a room ends a run: a field and a slab are their own. So does a
			-- row that begins one (e.run: a section of rows with no label of its own, after another's),
			-- and a row of another weight than the one above (the answer's own and what it points to
			-- never share a box: the player, 2026-12-11)
			local open = self.open == true
			if open and e.padBefore and e.padBefore > 0 then y = y - e.padBefore end
			local alone = e.slab or e.field or e.room or e.spine or e.leadAction
			local prev = entries[i - 1]
			local g
			if e.cells and not label and prev and (prev.cells or type(prev.label) == "table" and prev.label.cols) then
				g = tops[i - 1].cols
			elseif e.cells or type(label) == "table" and label.cols then
				local colW = width - 2 * (open and (e.insetX or 0) or 0)
				g = columns(entries, i, colW, tail)
			end
			-- a label of no words whose titles are not drawn (its run is no grid) is no label at all: no
			-- line, no break (R16 hoj: empty boxes between one section's rows)
			if type(label) == "table" and (label.text or "") == "" and not (g and g.titles) then label = nil end
			local starts = not label and not alone and prev and not (prev.slab or prev.field or prev.room or prev.spine or prev.leadAction)
				and (e.run or prev.weight ~= e.weight)
			if label or alone or starts then close(i - 1) end
			-- between two runs with no label between them, the room a label's words would stand over
			if starts and not (open and e.padBefore) then y = y - (open and 18 or PAD) end
			if label then
				local big = type(label) == "table" and label.big
				local aside = (type(label) == "table" and label.weight == "aside") or e.weight == "aside"
				local room
				if open then
					room = (e.padBefore ~= nil or i == 1) and 0 or 18
				else
					room = i == 1 and LABEL_OPEN or LABEL_ROOM
				end
				-- columns' titles that do not fit beside the label's words stand on a line under them
				if g and g.titles then
					local words = type(label) == "table" and label.text or label
					local effW = width - 2 * (open and (e.insetX or 0) or 0)
					g.lift = (open and 0 or LABEL_X) + wide(open and "p11" or (big and "row" or "caps"), words or "") + 16 + g.width > effW - tail
				end
				-- a small label stands 4 clear of its first row (lit, the row's line touched it)
				local headH = open and (aside and 19 or 21) or (big and 26 or 20)
				self.labelTops[i] = { y = y, room = room, h = room + headH + (g and g.lift and 16 or 0) }
				y = y - self.labelTops[i].h
			end
			local t = tops[i] or {}
			t.cols, t.y, t.ident = g, y, Style.Ident(entries, i)
			t.h = measure(t, e)
			tops[i] = t
			if not alone then self.first = self.first or i end
			-- its place in its run, for the bands
			t.nth = alone and 0 or i - self.first + 1
			y = y - t.h - (open and (e.padAfter or 0) or 0) - (i < n and (gap + (e.slab and 6 or 0)) or 0)
			if alone then close(i) end
		end
		self.laid, self.y = i, y
		if i >= n then
			close(n)
			for k = n + 1, #tops do tops[k] = nil end
		else
			WC.Background(layOn)
		end
	end
	-- the rest laid on the frames after, in the frame's one budget for background work
	function layOn(stop)
		if not list.entries or list.laid >= #list.entries then return true end
		local from = -(list.y or 0)
		list:Through(nil, stop)
		-- painted again only when what was laid starts within the painted span: rows below it change
		-- nothing shown, nor does a band growing below it (its painted end was already past the span;
		-- a scroll paints it anew). A repaint at every slice ran each 1-2 ms past its budget (frames
		-- of 8.6 ms on the release's machine; a Buy list is one band, so it repainted every slice)
		if not list.hi or from <= list.hi then
			list.lo = nil
			list:Paint()
		end
		if list.onGrow then list.onGrow(list.y) end
		return list.laid >= #list.entries
	end

	-- the content's span in view (at: how far down it is scrolled, h: its height): the rows within a
	-- view's height of it painted, again only when the view leaves what is painted
	function list:View(at, h)
		self.at, self.h = at or 0, h or 0
		if self.lo and self.at >= self.lo and self.at + self.h <= self.hi then return end
		self:Paint()
	end
	-- row i of the entries given its frame: its content (fill), then its words laid in it
	local function layRow(row, e, i, x)
		local s = list.tops[i]
		local open = list.open == true
		local insetX = open and (e.insetX or 0) or 0
		local w = math.max(20, list.width - 2 * insetX)
		local y = s.y
		row.open = open
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", content, "TOPLEFT", x + insetX, y)
		row:SetPoint("TOPRIGHT", content, "TOPRIGHT", -insetX, y)
		row:SetHeight(s.h)
		if open then
			row.rule:ClearAllPoints()
			row.rule:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
			row.rule:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
			row.activeWash:ClearAllPoints()
			row.activeWash:SetAllPoints(row)
		end
		if open and row.leadAction then
			local la = row.leadAction
			local bw = row.leadBtn and row.leadBtn:GetWidth() or 120
			local avail = math.max(40, w - bw - 18)
			row.right:Hide()
			row.chevron:Hide()
			for _, fs in ipairs(row.cellFs or {}) do fs:Hide() end
			row.text:ClearAllPoints()
			row.text:SetFontObject(Style.PanelFont(14))
			row.text:SetMaxLines(2)
			row.text:SetWidth(avail)
			row.text:SetPoint("TOPLEFT", row.face, "TOPLEFT", 0, 0)
			row.text:SetText(la.title or row.rawName or "")
			local titleH = math.ceil(row.text:GetStringHeight())
			local detailStr = la.detail or row.rawDetail or ""
			row.detail:ClearAllPoints()
			if detailStr ~= "" then
				row.detail:SetFontObject(Style.PanelFont(12))
				if row.detail.SetSpacing then row.detail:SetSpacing(Style.LINE_SPACING) end
				row.detail:SetMaxLines(0)
				row.detail:SetWordWrap(true)
				row.detail:SetWidth(avail)
				row.detail:SetPoint("TOPLEFT", row.face, "TOPLEFT", 0, -math.max(22, titleH + 6))
				row.detail:SetText(Style.Rich(detailStr))
				row.detail:Show()
			else
				row.detail:SetText("")
				row.detail:Hide()
			end
			if row.leadBtn then
				row.leadBtn:ClearAllPoints()
				row.leadBtn:SetPoint("CENTER", row.face, "TOPLEFT", w - bw / 2, -s.h / 2)
			end
			row:Paint()
			return
		end
		if row.detail.SetSpacing then row.detail:SetSpacing(0) end
		if row.slab then
			-- a slab: its name and its count along the top, its route along the foot
			row.text:ClearAllPoints()
			row.text:SetPoint("TOPLEFT", SLAB_X, -12)
			row.text:SetMaxLines(1)
			row.right:ClearAllPoints()
			row.right:SetWidth(0)
			row.right:SetMaxLines(1)
			row.right:SetPoint("TOPRIGHT", -SLAB_X, -12 - Style.Baseline(Style.SIZE.row, Style.SIZE.caption) * 2) -- Small, on the name's baseline
			local rw = row.right:IsShown() and math.ceil(row.right:GetStringWidth()) + 12 or 0
			row.text:SetWidth(math.max(1, w - 2 * SLAB_X - rw))
			row.detail:ClearAllPoints()
			row:LaySlab(w)
			return
		end
		if row.spine and row.spineArt then
			local sp, art = row.spine, row.spineArt
			local rightPad = open and (row.chevron:IsShown() and list.tail or 10) or list.tail
			local radius = Style.JOINT / 2
			local cx = open and 21.5 or radius
			local cy = open and -18 or -(6 + 10)
			local wireW = Style.Snap(row.face, 1)
			local st = sp.state or "queued"
			local isDone = st == "done"
			local isActive = st == "running" or st == "active" or st == "next"
			local jState = isDone and "done" or (not open and isActive) and "next" or nil
			local wirePad = open and 11 or radius
			if not sp.first then
				local topH = math.max(0, -(cy + wirePad))
				if topH > 0 then
					art.topWire:ClearAllPoints()
					art.topWire:SetPoint("TOP", row.face, "TOPLEFT", open and 21 or cx, 0)
					art.topWire:SetSize(wireW, topH)
					local wc = (not open and sp.prevDone) and Style.SAGE or Style.BRONZE
					art.topWire:SetVertexColor(wc[1], wc[2], wc[3], open and 0.61 or (sp.prevDone and 0.75 or 0.65))
					art.topWire:Show()
				else
					art.topWire:Hide()
				end
			else
				art.topWire:Hide()
			end
			if not sp.last then
				local botTop = cy - wirePad
				local botH = math.max(0, s.h + botTop)
				if botH > 0 then
					art.botWire:ClearAllPoints()
					art.botWire:SetPoint("TOP", row.face, "TOPLEFT", open and 21 or cx, botTop)
					art.botWire:SetSize(wireW, botH)
					local wc = (not open and isDone) and Style.SAGE or Style.BRONZE
					art.botWire:SetVertexColor(wc[1], wc[2], wc[3], open and 0.61 or (isDone and 0.75 or 0.65))
					art.botWire:Show()
				else
					art.botWire:Hide()
				end
			else
				art.botWire:Hide()
			end
			art.joint:Set(row.face, cx, cy, sp.index, jState)
			if isDone then
				art.joint.tick:SetVertexColor(Style.SAGE_TEXT[1], Style.SAGE_TEXT[2], Style.SAGE_TEXT[3], 1)
				art.joint.ring:SetVertexColor(Style.SAGE[1], Style.SAGE[2], Style.SAGE[3], 0.90)
				art.halo:Hide()
			elseif isActive then
				if open then
					art.joint.ring:SetVertexColor(unpack(Style.PANEL_INK.title))
					art.joint.num:SetTextColor(unpack(Style.PANEL_INK.title))
					art.halo:Hide()
				else
					art.halo:ClearAllPoints()
					art.halo:SetPoint("CENTER", row.face, "TOPLEFT", cx, cy)
					art.halo:SetSize(34, 34)
					art.halo:SetVertexColor(Style.GOLD[1], Style.GOLD[2], Style.GOLD[3], 0.30)
					art.halo:Show()
				end
			elseif st == "failed" then
				art.joint.ring:SetVertexColor(Style.TONE.bad[1], Style.TONE.bad[2], Style.TONE.bad[3], 0.95)
				art.halo:Hide()
			elseif st == "blocked" then
				art.joint.ring:SetVertexColor(Style.AMBER_TEXT[1], Style.AMBER_TEXT[2], Style.AMBER_TEXT[3], 0.95)
				art.halo:Hide()
			else
				art.halo:Hide()
			end
			local leftX = open and 44 or 38
			row.detail:ClearAllPoints()
			row.detail:SetText("")
			row.right:ClearAllPoints()
			row.right:SetFontObject(open and Style.PanelFont(11) or Style.FONT.caption)
			row.right:SetWidth(0)
			row.right:SetMaxLines(1)
			local rw = row.right:IsShown() and (math.ceil(row.right:GetStringWidth()) + (open and 10 or 12)) or 0
			if row.right:IsShown() then
				row.right:SetPoint("TOPRIGHT", row, "TOPRIGHT", -rightPad, open and -11 or (-6 - Style.FACT.topDrop))
			end
			row.text:ClearAllPoints()
			row.text:SetFontObject(open and Style.PanelFont(13) or Style.FONT.row)
			row.text:SetMaxLines(2)
			row.text:SetWidth(math.max(1, w - leftX - rightPad - rw))
			row.text:SetPoint("TOPLEFT", leftX, open and -10 or (-6 + Style.Line(Style.SIZE.row)))
			if row.body and row.body:IsShown() then
				local nameH = math.ceil(row.text:GetStringHeight())
				local bodyTop = open and math.max(29, 10 + nameH + 6) or (6 + nameH + 6)
				row.body:SetFontObject(open and Style.PanelFont(12) or Style.FONT.bodySmall)
				if row.body.SetSpacing then row.body:SetSpacing(Style.LINE_SPACING) end
				row.body:ClearAllPoints()
				row.body:SetPoint("TOPLEFT", row.face, "TOPLEFT", leftX, -bodyTop)
				row.body:SetWidth(math.max(1, w - leftX - rightPad))
			end
			if row.chevron:IsShown() then
				row.chevron:ClearAllPoints()
				row.chevron:SetPoint("RIGHT", row.face, "TOPRIGHT", -8, open and -18 or -(6 + Style.SIZE.row / 2))
			end
			row:Paint()
			return
		end
		if row.chevron:IsShown() then
			row.chevron:ClearAllPoints()
			row.chevron:SetPoint("RIGHT", -8, 0)
		end
		local lead = open and (row.iconed and (10 + row.iconSize + 10) or 10) or (INSET + (row.iconed and row.iconSize + 8 or 0))
		row.text:ClearAllPoints()
		local nameFont = open and Style.PanelFont(13) or Style.FONT.row
		local detailFont = open and Style.PanelFont(12) or Style.FONT.caption
		local nameSize = open and 13 or Style.SIZE.row
		local detailSize = open and 12 or Style.SIZE.caption
		local padY = open and 10 or PAD
		row.text:SetFontObject(nameFont)
		row.detail:SetFontObject(detailFont)
		row.right:SetFontObject(nameFont)
		for _, fs in ipairs(row.cellFs or {}) do fs:Hide() end
		local g = e.cells and s.cols
		if g then
			local tail = list.tail
			local words = math.max(1, w - lead - tail)
			local room = math.max(1, words - g.width - CELL_GAP)
			row.right:Hide()
			row.text:SetMaxLines(2)
			row.detail:SetMaxLines(0)
			row.text:SetWidth(room)
			row.detail:SetWidth(room)
			row.detail:ClearAllPoints()
			local detail = (row.detail:GetText() or "") ~= ""
			if detail then
				row.text:SetPoint("TOPLEFT", lead, -padY + Style.Line(nameSize))
			else
				row.text:SetPoint("LEFT", lead, Style.Line(nameSize))
			end
			row.cellFs = row.cellFs or {}
			local r, gg, b, a = row.right:GetTextColor()
			for j, cw in ipairs(g.w) do
				local fs = row.cellFs[j]
				if not fs then
					fs = row.face:CreateFontString(nil, "OVERLAY", nameFont)
					fs:SetJustifyH("RIGHT")
					fs:SetMaxLines(1)
					row.cellFs[j] = fs
				end
				fs:SetFontObject(nameFont)
				-- unknown in the caption's ink, as a table's (Lines.lua)
				local c = e.cells[j] == nil and not row.dim and (open and Style.PANEL_INK.mute or Style.CAPTION)
				fs:SetText(e.cells[j] or Style.UNKNOWN)
				if c then fs:SetTextColor(c[1], c[2], c[3], c[4] or 1) else fs:SetTextColor(r, gg, b, a) end
				fs:SetWidth(cw)
				fs:SetJustifyH(g.left[j] and "LEFT" or "RIGHT")
				fs:ClearAllPoints()
				-- its column's span: right edge off[j] from the grid's end, cw wide, on the name's line
				if detail then
					fs:SetPoint("TOPRIGHT", row, "TOPRIGHT", -(tail + g.off[j]), -padY + Style.Line(nameSize))
				else
					fs:SetPoint("RIGHT", row, "RIGHT", -(tail + g.off[j]), Style.Line(nameSize))
				end
				fs:Show()
			end
			if detail then
				row.detail:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -GAP)
			end
			row:Paint()
			return
		end
		if row.state then
			local tail = list.tail
			row.right:Hide()
			row.detail:ClearAllPoints()
			row.detail:SetText("")
			if row.state.rightStatus then
				local hasBody = row.body and row.body:IsShown()
				local rightPad = open and (row.chevron:IsShown() and tail or 10) or tail
				if row.icon and row.iconed then
					row.icon:ClearAllPoints()
					if open then
						row.icon:SetPoint("CENTER", row.face, "TOPLEFT", 10 + row.iconSize / 2, -10 - row.iconSize / 2)
					elseif hasBody then
						row.icon:SetPoint("CENTER", row.face, "TOPLEFT", INSET - 4 + row.iconSize / 2, -PAD - row.iconSize / 2 - 1)
					else
						row.icon:SetPoint("CENTER", row.face, "LEFT", INSET - 4 + row.iconSize / 2, 0)
					end
				end
				local countStr = row.state.count or ""
				local awayStr = row.state.away or ""
				local wordsStr = row.state.words or ""
				local rightVal = countStr ~= "" and countStr or awayStr
				if open then
					row.stateWords:SetFontObject(Style.PanelFont(11))
					row.count:SetFontObject(Style.PanelFont(11))
					row.distance:SetFontObject(Style.PanelFont(11))
					local statW = 0
					if wordsStr ~= "" then
						row.stateWords:SetWidth(0)
						statW = math.ceil(row.stateWords:GetStringWidth())
						row.stateWords:ClearAllPoints()
						row.stateWords:SetPoint("TOPRIGHT", row, "TOPRIGHT", -rightPad, -11)
						row.stateWords:SetWidth(statW)
						row.stateWords:Show()
					else
						row.stateWords:Hide()
					end
					local countW = 0
					if rightVal ~= "" then
						row.count:SetText(rightVal)
						row.count:SetWidth(0)
						countW = math.ceil(row.count:GetStringWidth())
						row.count:ClearAllPoints()
						row.count:SetPoint("TOPRIGHT", row, "TOPRIGHT", -rightPad - (statW > 0 and (statW + 10) or 0), -11)
						row.count:SetWidth(countW)
						row.count:Show()
					else
						row.count:Hide()
					end
					local tagGap = (statW > 0 and countW > 0) and 10 or 0
					local rightTaken = (statW + countW + tagGap) > 0 and (statW + countW + tagGap + 10) or 0
					row.text:SetMaxLines(2)
					row.text:SetWidth(math.max(1, w - lead - rightPad - rightTaken))
					row.text:SetPoint("TOPLEFT", lead, -10)
					local under = row.text
					if hasBody then
						local nameH = math.ceil(row.text:GetStringHeight())
						local bodyTop = math.max(29, 10 + nameH + 6)
						row.body:SetFontObject(Style.PanelFont(12))
						if row.body.SetSpacing then row.body:SetSpacing(Style.LINE_SPACING) end
						row.body:ClearAllPoints()
						row.body:SetPoint("TOPLEFT", row.face, "TOPLEFT", lead, -bodyTop)
						row.body:SetWidth(math.max(1, w - lead - rightPad))
						under = row.body
					end
					if awayStr ~= "" and countStr ~= "" then
						row.distance:ClearAllPoints()
						row.distance:SetPoint("TOPLEFT", under, "BOTTOMLEFT", 0, -4)
						row.distance:SetJustifyH("LEFT")
						row.distance:SetWidth(math.max(1, w - lead - rightPad))
						row.distance:Show()
					else
						row.distance:Hide()
					end
					row:Paint()
					return
				end
				local countW = 0
				if rightVal ~= "" then
					row.count:SetText(rightVal)
					row.count:SetWidth(0)
					countW = math.max(30, math.ceil(row.count:GetStringWidth()))
					row.count:ClearAllPoints()
					row.count:SetPoint("TOPRIGHT", row, "TOPRIGHT", -tail, -PAD - Style.FACT.topDrop)
					row.count:SetWidth(countW)
					row.count:Show()
				else
					row.count:Hide()
				end
				local statW = 0
				if wordsStr ~= "" then
					row.stateWords:SetWidth(0)
					statW = math.ceil(row.stateWords:GetStringWidth())
					row.stateWords:ClearAllPoints()
					row.stateWords:SetPoint("TOPRIGHT", row, "TOPRIGHT", -tail - (countW > 0 and (countW + 10) or 0), -PAD - Style.FACT.topDrop)
					row.stateWords:SetWidth(statW)
					row.stateWords:Show()
				else
					row.stateWords:Hide()
				end
				local rightTaken = (countW > 0 and (countW + 10) or 0) + (statW > 0 and (statW + 10) or 0)
				row.text:SetMaxLines(2)
				row.text:SetWidth(math.max(1, w - lead - tail - rightTaken))
				row.text:SetPoint("TOPLEFT", lead, -PAD + Style.Line(Style.SIZE.row))
				local under = row.text
				if hasBody then
					row.body:ClearAllPoints()
					row.body:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -4)
					row.body:SetWidth(math.max(1, w - lead - tail))
					under = row.body
				end
				if awayStr ~= "" and countStr ~= "" then
					row.distance:ClearAllPoints()
					row.distance:SetPoint("TOPLEFT", under, "BOTTOMLEFT", 0, -4)
					row.distance:SetJustifyH("LEFT")
					row.distance:SetWidth(math.max(1, w - lead - tail))
					row.distance:Show()
				else
					row.distance:Hide()
				end
				return
			end
			-- a state row (Style.StateRow): its name and count over its words and distance, fixed columns
			local z = Style.StateRow.Sizes()
			row.text:SetMaxLines(2)
			row.text:SetWidth(math.max(1, w - lead - tail - z.count))
			row.text:SetPoint("TOPLEFT", lead, -padY + Style.Line(nameSize))
			row.count:ClearAllPoints()
			row.count:SetPoint("TOPRIGHT", row, "TOPRIGHT", -tail, -padY + Style.Line(nameSize))
			row.count:SetWidth(z.count)
			row.stateWords:ClearAllPoints()
			row.stateWords:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -GAP)
			row.stateWords:SetWidth(math.max(1, w - lead - tail - z.away - 8))
			row.distance:ClearAllPoints()
			row.distance:SetJustifyH("RIGHT")
			row.distance:SetPoint("TOPLEFT", row.stateWords, "TOPRIGHT", 8, 0)
			row.distance:SetWidth(z.away)
			row:Paint()
			return
		end
		if row.icon and row.iconed then
			row.icon:ClearAllPoints()
			row.icon:SetPoint("CENTER", row.face, "LEFT", (open and 10 or (INSET - 4)) + row.iconSize / 2, 0)
		end
		-- the value and the chevron at the right; the words stop short of them
		local tail = list.tail
		if row.isSearch then tail = tail + 28 end
		if row.number and row.number:IsShown() then tail = tail + row.number:GetWidth() + 2 * (FIELD_ARROW + 3) end
		if row.picker and row.picker:IsShown() then tail = tail + row.picker:GetWidth() + 8 end
		local words = math.max(1, w - lead - tail)
		row.right:ClearAllPoints()
		row.right:SetWidth(0)
		row.right:SetMaxLines(1)
		local beside, rw = valueBeside(row.right:IsShown() and row.rawRight or "", e.rightSample, words)
		if beside then row.right:SetPoint("RIGHT", -tail, Style.Line(nameSize)) end
		local room = math.max(1, words - rw)
		local top = not beside or (row.detail:GetText() or "") ~= ""
		row.detail:ClearAllPoints()
		if (list.inline or e.inline) and (row.detail:GetText() or "") ~= "" then
			-- the detail right-aligned on the name's line, one line each, the name taking what
			-- it leaves (a few words beside a whole name, visual critique r3)
			row.text:SetMaxLines(1)
			row.detail:SetMaxLines(1)
			row.detail:SetWidth(0)
			local dw = math.min(math.ceil(row.detail:GetStringWidth()), math.floor((words - rw) / 2))
			local at = w - tail - rw - dw
			row.text:SetWidth(math.max(1, at - lead - 10))
			-- on the name's baseline (from the row's top with a value under it)
			if beside then
				row.text:SetPoint("LEFT", lead, Style.Line(nameSize))
				row.detail:SetPoint("LEFT", row, "LEFT", at, Style.Line(nameSize, detailSize))
			else
				row.text:SetPoint("TOPLEFT", lead, -padY + Style.Line(nameSize))
				row.detail:SetPoint("TOPLEFT", row, "TOPLEFT", at, -padY + Style.Line(nameSize, detailSize))
			end
			row.detail:SetWidth(math.max(1, dw))
		elseif row.isArea then
			-- a text area: its words from its top, as many lines as it is tall
			row.text:SetMaxLines(Style.AREA_LINES)
			row.text:SetWidth(room)
			row.text:SetPoint("TOPLEFT", lead, -padY + Style.Line(nameSize))
		else
			row.text:SetMaxLines(2)
			row.detail:SetMaxLines(0) -- as many lines as measured: the row grew to fit them
			row.text:SetWidth(room)
			row.detail:SetWidth(room)
			-- a name alone in its row's middle; over its detail (and a value under it) from the top
			if top then
				row.text:SetPoint("TOPLEFT", lead, -padY + Style.Line(nameSize))
			else
				row.text:SetPoint("LEFT", lead, Style.Line(nameSize))
			end
		end
		-- a value too long to stand beside the name: on its own line under it, the detail under that
		local under = row.text
		if not beside then
			row.right:SetMaxLines(2)
			row.right:SetWidth(words)
			row.right:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -GAP)
			under = row.right
		end
		if not (list.inline or e.inline) or (row.detail:GetText() or "") == "" then
			row.detail:SetPoint("TOPLEFT", under, "BOTTOMLEFT", 0, -GAP)
		end
		-- from the row's right, at most 40% of it: never under the name or the price
		if row.barShare then row.bar:SetWidth(math.max(2, w * 0.4 * math.min(1, row.barShare))) end
		row:Paint()
	end
	-- frames for the entries within a view's height of the view, the rest none
	function list:Paint()
		local entries = self.entries or {}
		local h = math.max(1, self.h or 0)
		local lo, hi = math.max(0, (self.at or 0) - h), (self.at or 0) + 2 * h
		self.lo, self.hi = lo, hi
		wipe(self.painted)
		local indent = self.indent or 0
		-- the first entry that may reach the window (tops run down in order)
		local tops = self.tops
		local laid = self.laid or 0
		local a, z = 1, laid
		while a < z do
			local m = math.floor((a + z) / 2)
			if -tops[m].y + tops[m].h < lo then a = m + 1 else z = m end
		end
		local nr, nl = 0, 0
		local lastOf = {}
		for _, run in ipairs(self.runs) do lastOf[run.last] = true end
		for i = a, laid do
			local s = tops[i]
			local lt = self.labelTops[i]
			if -(lt and lt.y or s.y) > hi then break end
			local e = entries[i]
			if lt then
				local open = self.open == true
				local text = e.label
				local big = type(text) == "table" and text.big
				local right = type(text) == "table" and text.right or ""
				local aside = (type(text) == "table" and text.weight == "aside") or e.weight == "aside"
				if type(text) == "table" then text = text.text end
				nl = nl + 1
				local l = self.pool[nl]
				if not l then
					l = makeLabel(content)
					self.pool[nl] = l
				end
				-- its columns' titles over the run's cells (Style.List's columns)
				for _, fs in ipairs(l.cols or {}) do fs:Hide() end
				local g = s.cols
				local titles = g and g.titles and g.names
				if open then
					local insetX = e.insetX or 0
					local lw = math.max(20, self.width - 2 * insetX)
					l.text:SetFontObject(Style.PanelFont(11))
					l.text:SetTextColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 1)
					l.text:ClearAllPoints()
					l.text:SetPoint("TOPLEFT", l, "TOPLEFT", 0, 0)
					l.text:SetText(text)
					l.right:SetFontObject(Style.PanelFont(11))
					l.right:SetTextColor(Style.PANEL_INK.mute[1], Style.PANEL_INK.mute[2], Style.PANEL_INK.mute[3], 1)
					l.right:ClearAllPoints()
					l.right:SetPoint("TOPRIGHT", l, "TOPRIGHT", 0, 0)
					l.right:SetText(right)
					l.right:SetShown(right ~= "")
					if titles then
						l.cols = l.cols or {}
						for j, t in ipairs(titles) do
							local fs = l.cols[j]
							if not fs then
								fs = l:CreateFontString(nil, "OVERLAY", Style.PanelFont(11))
								fs:SetJustifyH("RIGHT")
								fs:SetMaxLines(1)
								l.cols[j] = fs
							end
							fs:SetFontObject(Style.PanelFont(11))
							fs:SetTextColor(Style.PANEL_INK.mute[1], Style.PANEL_INK.mute[2], Style.PANEL_INK.mute[3], 1)
							fs:SetText(t)
							fs:SetWidth(g.w[j])
							fs:SetJustifyH(g.left[j] and "LEFT" or "RIGHT")
							fs:ClearAllPoints()
							fs:SetPoint("TOPRIGHT", l, "TOPRIGHT", -(self.tail + g.off[j]), g.lift and -16 or 0)
							fs:Show()
						end
					end
					if aside then
						l.rule:Hide()
						local tw = math.ceil(l.text:GetUnboundedStringWidth())
						local rw = right ~= "" and (math.ceil(l.right:GetUnboundedStringWidth()) + 10) or 0
						local avail = lw - tw - rw - 10
						if not (titles and titles[1] and not g.lift) and avail > 2 * Style.VINE_CAP then
							l.vine:ClearAllPoints()
							l.vine:SetPoint("TOPLEFT", l, "TOPLEFT", tw + 10, 2)
							l.vine:SetSize(avail, 16)
							l.vine:Show()
						else
							l.vine:Hide()
						end
					else
						l.vine:Hide()
						l.rule:ClearAllPoints()
						l.rule:SetPoint("TOPLEFT", l, "TOPLEFT", 0, -17)
						l.rule:SetPoint("TOPRIGHT", l, "TOPRIGHT", 0, -17)
						l.rule:Fit()
						l.rule:Show()
					end
					l:SetHeight(aside and 19 or 21)
					l:ClearAllPoints()
					l:SetPoint("TOPLEFT", content, "TOPLEFT", indent + insetX, lt.y - (lt.room or 0))
					l:SetPoint("RIGHT", content, "RIGHT", -insetX, 0)
					l:Show()
				else
					l.rule:Hide()
					-- a big label (a stop's name) is the Body face in gold: Title is the band's alone
					l.text:SetFontObject(big and Style.FONT.row or Style.FONT.caps)
					if big then l.text:SetTextColor(Style.GOLD[1], Style.GOLD[2], Style.GOLD[3]) end
					l.text:ClearAllPoints()
					l.text:SetPoint("LEFT", 0, 0)
					l.text:SetText(text)
					l.right:SetFontObject(Style.FONT.caption)
					l.right:ClearAllPoints()
					l.right:SetPoint("RIGHT", 0, 0)
					l.right:SetText(right)
					l.right:SetShown(true)
					if titles then
						l.cols = l.cols or {}
						for j, t in ipairs(titles) do
							local fs = l.cols[j]
							if not fs then
								fs = l:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
								fs:SetJustifyH("RIGHT")
								fs:SetMaxLines(1)
								l.cols[j] = fs
							end
							fs:SetFontObject(Style.FONT.caption)
							fs:SetText(t)
							fs:SetWidth(g.w[j])
							fs:SetJustifyH(g.left[j] and "LEFT" or "RIGHT")
							fs:ClearAllPoints()
							fs:SetPoint("RIGHT", l, "RIGHT", -g.off[j], g.lift and -16 or 0)
							fs:Show()
						end
					end
					-- the vine to the rows' right end, or short of the label's own words or titles there
					l.vine:ClearAllPoints()
					l.vine:SetPoint("LEFT", l.text, "RIGHT", 8, 0)
					if titles and titles[1] and not g.lift then l.vine:SetPoint("RIGHT", l.cols[1], "LEFT", -8, 0)
					elseif right == "" then l.vine:SetPoint("RIGHT", l, "RIGHT", self.tail, 0)
					else l.vine:SetPoint("RIGHT", l.right, "LEFT", -8, 0) end
					l.vine:Show()
					l:SetHeight(big and 24 or 16)
					l:ClearAllPoints()
					l:SetPoint("TOPLEFT", content, "TOPLEFT", indent + LABEL_X, lt.y - (i == 1 and LABEL_OPEN or LABEL_ROOM))
					-- its own right-hand words on the rows' values' edge
					l:SetPoint("RIGHT", content, "RIGHT", -self.tail, 0)
					l:Show()
				end
			end
			if -s.y + s.h >= lo and not e.room then
				-- A name may have arrived since layout. Reflow only when the height changed.
				if measure(s, e) ~= s.h then
					return self:Relay(entries, self.top, self.gap, indent, self.inline, self.width, self.chevrons)
				end
				nr = nr + 1
				local row = self.rows[nr] or makeRow()
				-- painted, and where, before it is filled: what fills it may ask whether it is in sight
				if row.entry ~= e or row.ident ~= s.ident then row.press = nil end
				row.entry, row.at, row.ident = e, i, s.ident
				self.painted[i] = row
				if self.fill then self.fill(row, e, i) end
				if e.cells and not s.cols then row:SetLines(e.name, s.detail) end
				layRow(row, e, i, indent)
				-- a hairline under each row; open lists draw rules on every non-spine/non-leadAction row,
				-- boxed lists omit the rule under a run's last row (its container's foot)
				local hideRule = e.field or e.slab or e.spine or e.leadAction or (not self.open and lastOf[i])
				row.rule:SetShown(not hideRule)
				row.rule:Fit()
				-- a row read across (its value on its name's line, nothing under it) is banded every
				-- other one of its run; a row with a line under its name never (Style.Band)
				row.band:SetShown(not e.spine and not e.leadAction and s.nth % 2 == 0 and s.nth > 0 and (e.right or e.money or e.number or e.cells) ~= nil
					and (row.rawDetail == "" or self.inline or e.inline) == true)
				row:Show()
			end
		end
		for j = nr + 1, #self.rows do
			local r = self.rows[j]
			r:Hide()
			r.entry = nil
			if self.open then
				r:ClearAllPoints()
				r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
				r:SetSize(1, 1)
			end
		end
		for j = nl + 1, #self.pool do
			local l = self.pool[j]
			l:Hide()
			if self.open then
				l:ClearAllPoints()
				l:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
				l:SetSize(1, 1)
			end
		end
		-- each run of rows in and near the view in its container (omitted in open mode: Astra spec)
		self.boxes = self.boxes or {}
		local boxes = 0
		if not self.open then
			local runs = self.runs
			-- the run still being laid, to what is laid of it
			if self.first and self.laid >= self.first then
				local a, z = tops[self.first], tops[self.laid]
				runs = { { y = a.y, h = a.y - z.y + z.h } }
				for _, run in ipairs(self.runs) do runs[#runs + 1] = run end
			end
			for _, run in ipairs(runs) do
				if -run.y <= hi and -run.y + run.h >= lo then
					boxes = boxes + 1
					self.boxes[boxes] = self.boxes[boxes] or Style.Container(content)
					self.boxes[boxes]:Set(indent, run.y, self.width, run.h)
				end
			end
		end
		for j = boxes + 1, #self.boxes do self.boxes[j]:Hide() end
		if self.added then
			self.added = nil
			WC.RereadCursor(content)
		end
	end
	-- whether any of a painted row lies in the view itself (rows are painted a view's height past it
	-- each way, so one shown may be out of sight)
	function list:Seen(row)
		local i = row.at
		if not (i and self.painted[i] == row) then return false end
		local s = self.tops[i]
		return -s.y + s.h > (self.at or 0) and -s.y < (self.at or 0) + (self.h or 0)
	end
	-- the row painted for the entry whose identity is ident, if it is in view
	function list:RowOf(ident)
		for _, row in pairs(self.painted) do
			if row.ident == ident then return row end
		end
	end
	return list
end

-- The controls' art (tools/art/make_control_art.py): the scroll bar's fleur
-- arrows, carved groove, bark borders and heartwood thumb, for the settings
-- page's controls. Each version its own names, as the stone's.
local CONTROL_VERSION = 3 -- make_control_art.py's VERSION
function Style.Control(piece)
	return ART .. "Control-" .. piece .. "-" .. CONTROL_VERSION
end
local function controlFont(name, colour)
	local f = _G[name] or CreateFont(name)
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
-- keep their cuts and the middle stretches.
local BUTTON_VERSION = 1 -- make_button_art.py's VERSION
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
