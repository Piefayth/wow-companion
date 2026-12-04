-- Blizzard's own look for our windows (WC.Style), and every page's parts. Only
-- virtual templates are inherited, into frames of ours: the dark dialog border
-- StaticPopups use (DialogTemplates.xml), with plain art if it is missing.
local Style = {}
WC.Style = Style

-- A controller button drawn as the game draws it for the pad in use: the
-- textured prompt icons Blizzard's own legends use for the active controller
-- (InputIconTextureSetUtility, InputIconTexture.lua: the PlayStation and Xbox
-- sets), at text size. A pad with no textured set (Nintendo layout) gets the
-- flat glyph strings (KEY_ABBR_<key>_SHP...) for its label style, then the
-- generic glyph, then the key name.
-- labelStyle reads "Shapes" on this client, not "Shp": both spellings map.
local GLYPH_SUFFIX = { Shp = "_SHP", Shapes = "_SHP", Ltr = "_LTR", Letters = "_LTR",
	Rev = "_REV", Reverse = "_REV", Reversed = "_REV" }
local GLYPH_SIZE = 20
-- the newer prompt art sits on a 76 x 75 canvas with padding round it; Blizzard
-- draws those 5 px past their bounds each side (InputIconTextureMixin
-- ApplyTextureLayout), so inline they are drawn that much larger
local PADDED = { width = 76, height = 75, scale = 76 / 66 }
-- the stick-press icons (L3, R3) carry a press arrow over the stick that takes a
-- third of the canvas: inline they are cut to the stick and its label (pixels
-- of the 76 x 75 canvas, measured from a screenshot), so the label can be read
local PRESS_CROP = { x0 = 10, x1 = 66, y0 = 27, y1 = 64 }
local function pressIcon(info)
	local w = info.width / (info.rightTexCoord - info.leftTexCoord)
	local h = info.height / (info.bottomTexCoord - info.topTexCoord)
	local left, top = info.leftTexCoord * w, info.topTexCoord * h
	local c = PRESS_CROP
	local width = math.floor(GLYPH_SIZE * (c.x1 - c.x0) / (c.y1 - c.y0) + 0.5)
	return ("|T%d:%d:%d:0:0:%d:%d:%d:%d:%d:%d|t"):format(info.file, GLYPH_SIZE, width, w, h,
		left + c.x0, left + c.x1, top + c.y0, top + c.y1)
end
-- the face buttons keep the flat glyphs: theirs are in the controller's own
-- colours, which the textured set draws in bronze
local FLAT = { PAD1 = true, PAD2 = true, PAD3 = true, PAD4 = true }
function WowCompanion_Glyph(key)
	-- a key or mouse button: its name as Key Bindings shows it ("Mouse Button 4")
	if not key:find("^PAD") then return GetBindingText(key) end
	local icons = not FLAT[key] and InputIconTextureSetUtility or nil
	local ok, atlas = icons ~= nil, nil
	if ok then ok, atlas = pcall(icons.GetNormalActiveInputIconButtonTexture, key) end
	local info = ok and type(atlas) == "string" and WC.HasAtlas(atlas)
	if info and info.width == PADDED.width and info.height == PADDED.height
		and (key == "PADLSTICK" or key == "PADRSTICK") and type(info.file) == "number" then
		return pressIcon(info)
	end
	if info then
		local size = GLYPH_SIZE
		if info.width == PADDED.width and info.height == PADDED.height then
			size = math.floor(GLYPH_SIZE * PADDED.scale + 0.5)
		end
		return ("|A:%s:%d:%d|a"):format(atlas, size, size)
	end
	local style
	pcall(function()
		local state = C_GamePad.GetDeviceMappedState(C_GamePad.GetActiveDeviceID())
		style = state and state.labelStyle
	end)
	return _G["KEY_ABBR_" .. key .. (GLYPH_SUFFIX[style or ""] or "")] or _G["KEY_ABBR_" .. key] or key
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
-- well's contents and under the vines); the window's top shadow is cut over
-- it (Window.lua, page.raised); its own stone lighter, nearer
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
-- in HEAD on the raised dark stone
function Style.Heading(parent)
	local h = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightMed2")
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
	local text = face:CreateFontString(nil, "OVERLAY", "GameFontNormal")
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

-- A scrolling list's items, each its name (row.text, up to two lines) over a
-- line of detail (row.detail), each the dark stone raised as a raised well is
-- (RAISED): a faint lit line along its top and left, a dark one along its
-- right and bottom closing it there, and a
-- shadow cast down onto what it lies on; chosen, the light stone, the same.
-- WC.Style.List(content, onEnter, onPress): list:Row(i) the i-th row, made once
-- (row:SetLines(name, detail), row:SetChosen(on), row.face for the caller's own
-- marks, row.entry what onEnter and onPress are given, onEnter again on a press
-- without onPress). onEnter is the row being chosen: as the cursor arrives, or
-- with the mouse at a click (its hover only lights the row).
-- list:Label(i, text) puts a label over row i at the next Lay: where a run of rows changes (a
-- plan's steps, "Price too low"), never a stop and never opened or closed (the player,
-- 2026-12-04: a group is never a row; CLAUDE.md). list:Lay(n, y, gap) stacks rows 1..n across
-- content from y down, gap apart, each label's room above its row, hides the rest and the labels
-- not given since the last Lay, and returns the y under them.
local LIST_ITEM_VERSION = 1 -- make_listitem_art.py's VERSION
local function listArt(piece) return ART .. "ListItem-" .. piece .. "-" .. LIST_ITEM_VERSION end
local PAD, GAP, INSET = 8, 2, 14 -- the words' inset top and bottom, between the lines, from the left
local function listStone(row, which)
	local tex = row:CreateTexture(nil, "BACKGROUND")
	Style.Stone(tex, which)
	tex:SetAllPoints()
	return tex
end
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
-- A progress bar: a bronze fill in the bark rim over a dark ground, its words centred over it (the
-- Prices tab's scan, the Compendium's and Explore's wait for the journal). Style.Progress(parent)
-- -> bar (a frame 20 high, placed by its maker); bar:Set(done, total, words).
function Style.Progress(parent)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetHeight(20)
	local fill = CreateFrame("StatusBar", nil, bar)
	fill:SetAllPoints()
	fill:SetStatusBarTexture("Interface/TargetingFrame/UI-StatusBar")
	fill:SetStatusBarColor(unpack(Style.BRONZE))
	local back = fill:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.45)
	local rim = CreateFrame("Frame", nil, bar)
	rim:SetAllPoints()
	rim:SetFrameLevel(fill:GetFrameLevel() + 2)
	Style.BarkRim(rim, -1, -1, -1, -1)
	local text = Style.Font(rim, "GameFontHighlightSmall")
	text:SetPoint("CENTER")
	text:SetJustifyH("CENTER")
	function bar:Set(done, total, words)
		fill:SetMinMaxValues(0, math.max(1, total))
		fill:SetValue(math.min(done, total))
		text:SetText(words or "")
	end
	return bar
end
local function shown(parts, on) for _, p in ipairs(parts) do p:SetShown(on) end end
local ROW_CAST = 6
local function makeRow(row)
	local p = { idle = { listStone(row, "you") }, chosen = { listStone(row, "claude") } }
	-- lit along the top and left, dark along the right and bottom
	for i, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" } }) do
		local line = row:CreateTexture(nil, "BORDER")
		line:SetPoint(edge[1])
		line:SetPoint(edge[2])
		if i % 2 == 1 then line:SetHeight(1) else line:SetWidth(1) end
		if i <= 2 then
			line:SetBlendMode("ADD")
			line:SetColorTexture(1, 1, 1, RAISED.rim)
		else
			line:SetColorTexture(0, 0, 0, 0.6)
		end
	end
	-- the shadow on the content under every row, so the row below lies over it
	local dark, clear = CreateColor(0, 0, 0, RAISED.alpha), CreateColor(0, 0, 0, 0)
	local down = row:GetParent():CreateTexture(nil, "BACKGROUND")
	down:SetColorTexture(1, 1, 1, 1)
	down:SetPoint("TOPLEFT", row, "BOTTOMLEFT")
	down:SetPoint("TOPRIGHT", row, "BOTTOMRIGHT")
	down:SetHeight(ROW_CAST)
	down:SetGradient("VERTICAL", clear, dark)
	p.cast = { down }
	return p
end
local LABEL_PAD = 16 -- a label's room above its row beyond its words' height
function Style.List(content, onEnter, onPress)
	local list = { rows = {}, labels = {}, pool = {} }
	function list:Label(i, text) self.labels[i] = text end
	function list:Row(i)
		local row = self.rows[i]
		if row then return row end
		-- the cursor is told once, at Lay
		row = WC.ChildFrame("Button", content, true)
		row.face = WC.ChildFrame("Frame", row, true)
		self.added = true
		row.parts = makeRow(row)
		-- the words over the row's art
		row.face:SetAllPoints()
		row.face:SetFrameLevel(row:GetFrameLevel() + 3)
		row.text = row.face:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		row.text:SetJustifyH("LEFT")
		row.text:SetMaxLines(2)
		-- its width set by Lay: a width from two anchors is resolved only at
		-- the next layout, so a height measured at once wrapped at the old one
		row.text:SetPoint("TOPLEFT", INSET, -PAD)
		row.detail = row.face:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.detail:SetJustifyH("LEFT")
		row.detail:SetWordWrap(false)
		row.detail:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -GAP)
		row.detail:SetPoint("RIGHT", -8, 0)
		function row:SetLines(name, detail)
			self.text:SetText(name)
			self.detail:SetText(detail or "")
		end
		function row:SetChosen(on)
			if self.chosen == on then return end
			self.chosen = on
			self.text:SetTextColor(unpack(on and Style.NAME_LIT or Style.NAME))
			shown(self.parts.idle, not on)
			shown(self.parts.chosen, on)
		end
		row:SetChosen(false)
		Style.Hover(row)
		-- with the mouse, a hover lights the row (Style.Hover) and a click chooses
		-- it; a right click chooses it and opens the page's menu, as triangle does
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		row:SetScript("OnEnter", function(b) if b.entry and not WC.Mouse() then onEnter(b.entry, b) end end)
		row:SetScript("OnClick", function(b, button)
			if not b.entry then return end
			if button == "RightButton" then
				onEnter(b.entry, b)
				if WC.Window and WC.Window.Menu then WC.Window.Menu() end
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
	function list:Lay(n, y, gap)
		local w = math.max(1, content:GetWidth() - INSET - 8)
		local used = 0
		for i, row in ipairs(self.rows) do
			local p = row.parts
			if i > n then
				row:Hide()
				shown(p.cast, false)
			else
				local text = self.labels[i]
				if text then
					-- the label in the room above the row, its words wrapped to the row's width
					used = used + 1
					local h = self.pool[used]
					if not h then
						h = Style.Heading(content)
						h:SetJustifyH("LEFT")
						self.pool[used] = h
					end
					h:SetWidth(w)
					h:SetText(text)
					h:ClearAllPoints()
					h:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y - LABEL_PAD / 2)
					h:Show()
					y = y - math.floor(h:GetStringHeight() + LABEL_PAD + 0.5)
				end
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
				row:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, y)
				row.text:SetWidth(w)
				local h = 2 * PAD + row.text:GetStringHeight()
				if (row.detail:GetText() or "") ~= "" then h = h + GAP + row.detail:GetStringHeight() end
				row:SetHeight(math.floor(h + 0.5))
				shown(p.cast, true)
				row:Show()
				y = y - row:GetHeight() - (i < n and gap or 0)
			end
		end
		for j = used + 1, #self.pool do self.pool[j]:Hide() end
		wipe(self.labels)
		if self.added then
			self.added = nil
			WC.RereadCursor(content)
		end
		return y
	end
	return list
end

-- A list's levels: a list of sets the player picks one of (zones, kinds, quick picks), where
-- cross on a set makes the list its things and circle comes back to the set it left (the player,
-- 2026-12-04: a group is never a row that opens in place). Style.Levels() -> levels:
-- levels:Push(level, from) enters level ({ key, head, ... }, the caller's), from the row key the
-- cursor was on; levels:Pop() leaves the deepest, giving back the row key it was entered from (the
-- cursor goes back to it); levels:Top() the deepest (nil at the first), levels:Depth(), levels:Reset();
-- levels:Head(first) the list's heading: the deepest level's head, else first; levels:Circle(onPop)
-- what circle does: back out a level (onPop(fromKey) told after), nil at the first level, where
-- circle is the window's own.
function Style.Levels()
	local stack = {}
	local levels = {}
	function levels:Push(level, from) stack[#stack + 1] = { level = level, from = from } end
	function levels:Pop()
		local t = table.remove(stack)
		return t and t.from
	end
	function levels:Top() return stack[#stack] and stack[#stack].level end
	function levels:Depth() return #stack end
	function levels:Reset() wipe(stack) end
	function levels:Head(first) return stack[#stack] and stack[#stack].level.head or first end
	function levels:Circle(onPop)
		if #stack == 0 then return nil end
		return function() onPop(self:Pop()) end
	end
	return levels
end

-- A page of a list and the chosen item's details (the Errands, Auction, Prices
-- and Loot tabs): the list in a raised well of dark stone down the left, as Settings'
-- section names are, a heading over its rows in a cut in it, scrolled
-- with the chat's bar (WC.ScrollBar); the details on the light stone beside
-- it, the thick vine down the seam. width: the list's right edge from the
-- page's left; head: its heading's band; onWidth(): the rows' width changed
-- (their heights follow their words' wrapping). Returns { list (list.header),
-- scroll, content (the rows' parent), detail, seam (over the spine, for
-- vines grown out of it) }.
function Style.ListPage(p, LIST, HEAD, onWidth)
	local S = Style
	local BX, BY, SEAM = S.BLEED_X, S.BLEED_Y, S.SEAM
	-- the wells, to the page well's floor, and the thick vine down their seam:
	-- the list's dark well raised, as Settings' is (S.Well), the details' lower,
	-- taking its shadow down their left edge, under the spine
	S.PageRock(p)
	local dark = S.Well(p, "you", S.DEEPER, true)
	dark:SetPoint("TOPLEFT", -BX, BY)
	dark:SetPoint("BOTTOMRIGHT", p, "BOTTOMLEFT", LIST, -BY)
	local light = S.Well(p, "claude", nil, false, { "Top" })
	light:SetPoint("TOPLEFT", LIST + SEAM, BY)
	light:SetPoint("BOTTOMRIGHT", BX, -BY)
	p.raised = dark
	local cast = CreateFrame("Frame", nil, p)
	cast:SetAllPoints()
	S.CastOn(cast, light, "LEFT")
	local seam = CreateFrame("Frame", nil, p)
	seam:SetAllPoints()
	S.OverShade(p, { cast, seam, S.SpineCovers(seam, S.Spine(seam, p, LIST + SEAM / 2)) })

	-- the list: its heading, then the rows and what is done, scrolling under it
	local list = CreateFrame("Frame", nil, p)
	list:SetPoint("TOPLEFT", -BX, 0)
	list:SetPoint("BOTTOMRIGHT", p, "BOTTOMLEFT", LIST, -BY)
	list.header = S.Heading(list)
	list.header:SetPoint("TOP", list, "TOP", 0, -4)
	-- the rows in a cut in the raised panel: a sunk well of the dark stone in
	-- the bark rim, the scroll inside it and the bar beside it on the panel
	local BAR = 6 + WC.ScrollBar.ROOM
	local L, TOP, R, B = 10, -HEAD + 2, BAR - 2, 10 -- the cut's sides in from the list's
	local stone = S.Well(list, "you", 0.45, false)
	stone:SetPoint("TOPLEFT", list, "TOPLEFT", L, TOP)
	stone:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -R, B)
	local rim = CreateFrame("Frame", nil, list)
	rim:SetAllPoints()
	rim:SetFrameLevel(list:GetFrameLevel() + 6)
	-- the ring lies from 4 in the nine-slice's box: set out round the cut
	S.BarkRim(rim, L - 3, -TOP - 3, R - 3, B - 3)
	local scroll = CreateFrame("ScrollFrame", nil, list)
	scroll:SetPoint("TOPLEFT", L, TOP)
	scroll:SetPoint("BOTTOMRIGHT", -R, B)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)
	-- the rows' heights follow their words' wrapping, so the width first
	scroll:SetScript("OnSizeChanged", function(_, w) content:SetWidth(w) onWidth() end)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local most = math.max(0, content:GetHeight() - self:GetHeight())
		self:SetVerticalScroll(math.min(most, math.max(0, self:GetVerticalScroll() - delta * 30)))
	end)
	-- the bar beside the cut, clear of the spine's bark; its column runs 9
	-- under its frame's top and 12 over its foot
	local barWell = CreateFrame("Frame", nil, list)
	barWell:SetPoint("TOPRIGHT", -6, TOP + 7)
	barWell:SetPoint("BOTTOMRIGHT", -6, B - 10)
	barWell:SetWidth(40)
	WC.MarkIgnored((WC.ScrollBar.Build(barWell, scroll, 0, list:GetFrameLevel())))

	-- the chosen thing's details, on the light stone
	local detail = CreateFrame("Frame", nil, p)
	detail:SetPoint("TOPLEFT", LIST + SEAM + 12, 0)
	detail:SetPoint("BOTTOMRIGHT")
	return { list = list, scroll = scroll, content = content, detail = detail, seam = seam }
end

-- The details as a ledger: Bands and plates (the Loot tab's, the player's pick, 2026-12-02,
-- docs/looks.md; the Compendium's too).
-- The head on a plate of the dark stone, the name over the grey line at the
-- left and the total at the right; each section's name on a narrow plate; the
-- rows between, the dark stone every other row (light under a plate), carried
-- on, empty, to the foot plate with the page's button centred on it; a medium
-- vine along every plate's edge. The stone bleeds to the well: from the seam
-- (x -12) to its floor (x w + 9), y 7 to -(h + 7).
-- Between sections the heading plate stands taller above its label, so a gap
-- is the plate's own stone (the window's grey rock there read as empty space,
-- the player, 2026-12-02) and never a taller row; the dark bands are lighter
-- than the plates ("a coherent background").
-- Style.Ledger(detail) -> ledger: ledger:Draw(doc), ledger:Clear(), and ledger:Text(x, y, value,
-- object, width, justify, colour) for a line of its own. doc: { title, sub (the grey line), big
-- (at the right), sections = { { label, right, rows = { { texture, quality, name, count, worth } } } } },
-- and for a page whose details scroll (the Compendium's): head (the head's height, HEAD_H unless
-- given), aside (a width kept clear at the head's right, its box told to doc.place(x, top, width,
-- height): the Compendium's map), bigLine (the total as a third line under the grey one, the head's
-- width less the aside, not at the right), twoLine (each row on two lines, the name across it: a
-- narrow pane's), gap (a section plate's extra height, SECTION_GAP unless given), start (the first
-- row drawn, counting every section's rows from
-- 1: its section's plate drawn over it), and onRow(i, y, height, row) told of each row drawn (the
-- page lays a cursor stop on it); Draw then gives the last row drawn and the number of rows.
-- Every row the same height on every page; on a page that does not scroll, what does not fit is
-- "and N more" (the player, 2026-12-02: rows squeezed to fit a long page read cramped beside a
-- short one's), and on one that does, the foot says how many are below.
local HEAD_H, PLATE_H, PLATE_SHADE, BAND_SHADE = 56, 24, 0.62, 0.8
local FOOT, ROW_H = 34, 26
local SECTION_GAP = 14 -- every section plate after the first stands this much taller
local ROW_TWO = 36 -- a row on two lines (doc.twoLine: a narrow pane's)
local COUNT_W, WORTH_W = 136, 96 -- the count holds "100%  (12 of 471)" (2026-12-02)
local RIGHT_AT = 0.5 -- a section plate's words on its right start this share across (none: the label has it all)
function Style.Ledger(detail)
	local S = Style
	-- the ledger's parts, reused at each draw
	local texts, icons, vines, stones = {}, {}, {}, {}
	local nText, nIcon, nVine, nStone = 0, 0, 0, 0
	local ledger = {}
	function ledger:Clear()
		nText, nIcon, nVine, nStone = 0, 0, 0, 0
		for _, t in ipairs(texts) do t:Hide() end
		for _, i in ipairs(icons) do i:Hide() end
		for _, v in ipairs(vines) do v:Hide() end
		for _, t in ipairs(stones) do t:Hide() end
	end

	local function text(x, y, value, object, width, justify, colour)
		nText = nText + 1
		local t = texts[nText]
		if not t then
			t = S.Font(detail)
			t:SetWordWrap(false)
			texts[nText] = t
		end
		t:SetFontObject(object)
		t:SetTextColor(unpack(colour or { 1, 1, 1 }))
		t:SetJustifyH(justify or "LEFT")
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", x, y)
		t:SetWidth(width)
		t:SetText(value)
		t:Show()
		return t
	end

	local function icon(x, y, size, texture, quality)
		nIcon = nIcon + 1
		local i = icons[nIcon]
		if not i then
			i = WC.ChildFrame("Frame", detail, true)
			i.tex = i:CreateTexture(nil, "ARTWORK")
			i.tex:SetAllPoints()
			i.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
			i.border = i:CreateTexture(nil, "OVERLAY")
			i.border:SetTexture([[Interface\Common\WhiteIconFrame]])
			i.border:SetAllPoints()
			icons[nIcon] = i
		end
		i:ClearAllPoints()
		i:SetPoint("TOPLEFT", x, y)
		i:SetSize(size, size)
		i.tex:SetTexture(texture)
		local colour = quality and ITEM_QUALITY_COLORS[quality]
		i.border:SetShown(colour ~= nil)
		if colour then i.border:SetVertexColor(colour.r, colour.g, colour.b) end
		i:Show()
	end

	-- a medium vine across the details along y (its line's centre), capped at the right
	local function vine(y, w)
		nVine = nVine + 1
		local v = vines[nVine]
		if not v then
			v = WC.ChildFrame("Frame", detail, true)
			v:SetHeight(16)
			S.VineLine(v, "", false, false, true)
			vines[nVine] = v
		end
		v:ClearAllPoints()
		v:SetPoint("TOPLEFT", -10, y + 8)
		v:SetWidth(w + 17)
		v:Show()
	end

	-- the dark stone from y1 down to y2, the details' full bleed across
	local function stone(y1, y2, w, shade)
		nStone = nStone + 1
		local t = stones[nStone]
		if not t then
			t = detail:CreateTexture(nil, "BACKGROUND")
			stones[nStone] = t
		end
		S.Stone(t, "you", shade or PLATE_SHADE)
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", -14, y1)
		t:SetPoint("BOTTOMRIGHT", detail, "TOPLEFT", w + 9, y2)
		t:Show()
	end

	-- a plate: the dark stone with a vine on each edge inside the details
	local function plate(y1, y2, w, bottom)
		stone(y1, y2, w)
		if y1 < 0 then vine(y1, w) end
		if y2 > bottom then vine(y2, w) end
	end

	-- a row: the name, its count and its worth in columns at the right; on two lines (two), the
	-- name across the row over the count at the left and the worth at the right
	local function ledgerRow(y, w, h, r, two)
		local x0, x1 = 2, w - 2
		local mid = y - math.floor((h - 12) / 2)
		local x = x0
		if r.texture then
			local size = two and 24 or math.max(12, h - 4)
			icon(x0, y - math.floor((h - size) / 2), size, r.texture, r.quality)
			x = x0 + size + 6
		end
		-- a row of words alone (no count, no worth) has the row's whole width
		local alone = (r.count or "") == "" and (r.worth or "") == ""
		if two and not alone then
			text(x, y - 4, r.name, "GameFontHighlightSmall", x1 - x)
			text(x, y - 20, S.GREY .. (r.count or "") .. "|r", "GameFontHighlightSmall", math.floor((x1 - x) * 0.55))
			text(x + math.floor((x1 - x) * 0.55), y - 20, r.worth or "", "GameFontHighlightSmall", x1 - x - math.floor((x1 - x) * 0.55), "RIGHT")
			return
		end
		text(x, mid, r.name, "GameFontHighlightSmall", alone and x1 - x or x1 - x - COUNT_W - WORTH_W)
		if alone then return end
		text(x1 - COUNT_W - WORTH_W, mid, S.GREY .. (r.count or "") .. "|r", "GameFontHighlightSmall", COUNT_W, "RIGHT")
		text(x1 - WORTH_W, mid, r.worth or "", "GameFontHighlightSmall", WORTH_W, "RIGHT")
	end

	local function drawDoc(doc)
		local w, h = detail:GetWidth(), detail:GetHeight()
		local top, bottom = 7, -(h + 7)
		local headH = doc.head or HEAD_H
		local aside = doc.aside or 0
		-- the head: the name over the grey line as one block centred on the plate,
		-- the total centred on the block, left of what is set aside at its right
		plate(top, -headH, w, bottom)
		local cy = math.floor((top - headH) / 2)
		local tw = aside > 0 and w - aside - 10 or doc.bigLine and w - 4 or w * 0.62
		text(2, cy + 16, doc.title, "GameFontNormalLarge", tw, "LEFT", S.NAME_LIT)
		if doc.sub then text(2, cy - 6, S.GREY .. doc.sub .. "|r", "GameFontHighlightSmall", tw) end
		if doc.place then doc.place(w - aside, -2, aside, headH - 4) end
		if doc.big then
			if aside > 0 or doc.bigLine then
				text(2, cy - 26, doc.big, "GameFontNormal", tw)
			else
				text(w * 0.4, cy + 10, doc.big, "GameFontNormalHuge", w * 0.6 - 2, "RIGHT")
			end
		end
		local footTop = -(h - FOOT - 10)
		local sections = doc.sections or {}
		local lines = 0
		for _, s in ipairs(sections) do
			lines = lines + #s.rows
		end
		local scrolls = doc.onRow ~= nil
		local start = scrolls and math.max(1, math.min(doc.start or 1, lines)) or 1
		local rowH = doc.twoLine and ROW_TWO or ROW_H
		local y, drawn, n, index, last = -headH, 0, 0, 0, 0
		local function band()
			n = n + 1
			if n % 2 == 0 then stone(y, y - rowH, w, BAND_SHADE) end
		end
		for i, s in ipairs(sections) do
			-- a section wholly above the start is passed over, its rows counted
			if index + #s.rows < start then
				index = index + #s.rows
				drawn = drawn + #s.rows
			else
				if s.label then
					-- after the first drawn, the plate stands SECTION_GAP taller above its label
					local gap = (y < -headH) and (doc.gap or SECTION_GAP) or 0
					if y - gap - PLATE_H - rowH < footTop then break end
					plate(y, y - gap - PLATE_H, w, bottom)
					y = y - gap
					-- the label at the left, what is said of the section across the rest
					local right = s.right or ""
					text(2, y - 6, s.label, "GameFontNormal", right == "" and w - 4 or RIGHT_AT * w - 4, "LEFT", S.HEAD)
					if right ~= "" then text(RIGHT_AT * w, y - 6, right, "GameFontNormal", (1 - RIGHT_AT) * w - 2, "RIGHT", S.HEAD) end
					y = y - PLATE_H
					n = 0
				end
				local full = false
				for _, r in ipairs(s.rows) do
					index = index + 1
					if index >= start then
						if not scrolls and y - 2 * rowH < footTop and drawn + 1 < lines then
							band()
							text(2, y - math.floor((rowH - 12) / 2), ("%sand %d more|r"):format(S.GREY, lines - drawn), "GameFontHighlightSmall", w)
							y = y - rowH
							drawn = lines
							full = true
							break
						end
						if scrolls and y - rowH < footTop then
							full = true
							break
						end
						band()
						ledgerRow(y, w, rowH, r, doc.twoLine)
						if scrolls then doc.onRow(index, y, rowH, r) end
						last = index
						y = y - rowH
					end
					drawn = drawn + 1
				end
				if full or drawn >= lines then break end
			end
		end
		while y - rowH >= footTop do
			band()
			y = y - rowH
		end
		plate(footTop, bottom, w, bottom)
		if scrolls and last < lines then
			text(2, footTop - 8, ("%s%d more below|r"):format(S.GREY, lines - last), "GameFontHighlightSmall", w * 0.3)
		end
		if scrolls and start > 1 then
			text(w * 0.7, footTop - 8, ("%s%d above|r"):format(S.GREY, start - 1), "GameFontHighlightSmall", w * 0.3 - 2, "RIGHT")
		end
		return last, lines
	end
	function ledger:Text(...) return text(...) end
	function ledger:Draw(doc) return drawDoc(doc) end
	return ledger
end

-- The details' parts. DetailTitle: the chosen thing's name across the top.
-- DetailHead: that, a state line under it and a centred note for when nothing
-- is chosen; detail:ShowHead(on) shows the first two or the note.
function Style.DetailTitle(detail)
	local S = Style
	detail.title = S.Font(detail, "GameFontNormalLarge", S.NAME_LIT)
	detail.title:SetPoint("TOPLEFT", 0, -4)
	detail.title:SetPoint("RIGHT", -4, 0)
	detail.title:SetMaxLines(2)
end
function Style.DetailHead(detail)
	local S = Style
	S.DetailTitle(detail)
	detail.state = S.Font(detail, "GameFontHighlight")
	detail.state:SetPoint("TOPLEFT", detail.title, "BOTTOMLEFT", 0, -6)
	detail.state:SetPoint("RIGHT", -4, 0)
	detail.empty = S.Font(detail, "GameFontHighlight", S.DIM)
	detail.empty:SetPoint("CENTER", 0, 20)
	detail.empty:SetWidth(300)
	detail.empty:SetJustifyH("CENTER")
	function detail:ShowHead(on)
		self.title:SetShown(on)
		self.state:SetShown(on)
		self.empty:SetShown(not on)
	end
end
-- n rows of a bronze name and its value; place(label, i, value) anchors each
-- name. detail:Fact(i, name, value) fills one, detail:HideFacts() clears them.
function Style.DetailFacts(detail, n, place)
	local S = Style
	detail.facts = {}
	for i = 1, n do
		local label = S.Font(detail, "GameFontNormal", S.LABEL)
		label:SetWidth(96)
		label:SetJustifyH("RIGHT")
		local value = S.Font(detail, "GameFontHighlight")
		value:SetPoint("TOPLEFT", label, "TOPRIGHT", 10, 0)
		value:SetPoint("RIGHT", detail, "RIGHT", -4, 0)
		place(label, i, value)
		detail.facts[i] = { label = label, value = value }
	end
	function detail:Fact(i, name, value)
		local f = self.facts[i]
		f.label:SetText(name)
		f.value:SetText(value)
		f.label:Show()
		f.value:Show()
	end
	function detail:HideFacts()
		for _, f in ipairs(self.facts) do f.label:Hide() f.value:Hide() end
	end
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
	f:CopyFontObject(GameFontHighlight)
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
