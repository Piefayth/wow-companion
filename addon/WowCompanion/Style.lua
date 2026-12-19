-- Blizzard's own look for our windows (WC.Style): surfaces, palette, typography,
-- formatters, and visual primitives. Controls, tooltips, summaries, and virtualized
-- lists attach to WC.Style in StyleControls.lua, StyleTip.lua, StyleSummary.lua, and StyleList.lua.
WC.Style = WC.Style or {}
local Style = WC.Style

-- Retire the active prefix from the tail so even a cancelled layout leaves
-- an exact count of regions still shown.
function Style.HideUnused(pool, n, pace)
	for i = pool.used or 0, n + 1, -1 do
		pool[i]:Hide()
		if pace then pool.used = i - 1; pace() end
	end
	pool.used = n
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

-- Our own stone (Art/, made by tools/art/make_slate.py): a dark, fine-grained
-- slate in two values, the backing of our windows' text; the lighter one under
-- what is read, the darker under what the player does (their turns, the scroll
-- gutter). The game keeps a texture it has loaded for
-- the session under its path, so a changed file needs a new name to show
-- without a restart: each version gets its own names (make_slate.py reads
-- this number).
local STONE_VERSION = 6
local ART = [[Interface\AddOns\WowCompanion\Art\]]
Style.ART = ART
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

-- The controls' art (tools/art/make_control_art.py): the scroll bar's fleur
-- arrows, carved groove, bark borders and heartwood thumb, for the settings
-- page's controls. Each version its own names, as the stone's.
local CONTROL_VERSION = 3 -- make_control_art.py's VERSION
function Style.Control(piece)
	return ART .. "Control-" .. piece .. "-" .. CONTROL_VERSION
end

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
Style.GREY, Style.GOOD, Style.BAD = "|cff8c8c8c", "|cff7fd07f", "|cffe0786a"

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
-- a label's vine run edge to edge, a map fills its frame). The motion::tabs::chrome_clearance
-- test checks the dimensions of these containers.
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
-- bottom (tools/art/make_cover_art.py), in a frame of owner's over the spine;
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

-- The window's four sizes of words on the game's face: TITLE (20) where you are, in gold (a page's
-- title, a slab's or stop's name, a panel's heading, a lead metric); ROW (16) headings, names,
-- values, facts and legends, in parchment; BODY (14) multi-line prose paragraphs with 5-unit line
-- spacing, in softer parchment; CAPTION (13) short metadata (a second line, an age, a crumb, a
-- chip, a tab's name), parchment at 80%; CAPS (13) gold capitals for a run's label. Words of two
-- sizes on one line share a baseline: the smaller stands Style.Baseline(larger, smaller) under the
-- larger's middle.
Style.PARCHMENT = { 0.96, 0.92, 0.82 }
Style.CAPTION = { 0.96, 0.92, 0.82, 0.8 }
Style.SAGE = { 0.46, 0.72, 0.50 }
Style.SAGE_TEXT = { 0.57, 0.82, 0.59 }
Style.AMBER_TEXT = { 0.90, 0.69, 0.39 }
Style.BAR_GOLD = { 0.78, 0.62, 0.32 }
Style.PARA_GAP = 10
Style.LINE_SPACING = 5
-- how many: the chart's volume strip and a rung's depth bar (cool, never the selection's bronze)
Style.VOLUME = { 0.55, 0.68, 0.82 }
Style.GOLD = { 1, 0.82, 0 }
-- a value's tone as a colour where a change is drawn: better green, worse red (WC.Lines' facts and table
-- cells; Style.GOOD and BAD are text escapes for words)
Style.TONE = { good = { 0.55, 0.92, 0.55 }, bad = { 1, 0.5, 0.42 } }
Style.FONT = { title = "WowCompanionFontTitle", row = "WowCompanionFontRow", body = "WowCompanionFontBody",
	caption = "WowCompanionFontCaption", caps = "WowCompanionFontCaps" }
do
	local face = GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont() or [[Fonts\FRIZQT__.TTF]]
	local function font(name, size, colour)
		local f = _G[name] or CreateFont(name)
		if f.SetFont then f:SetFont(face, size, "") end
		if f.SetTextColor then f:SetTextColor(colour[1], colour[2], colour[3], colour[4] or 1) end
		if f.SetShadowOffset then f:SetShadowOffset(1, -1) end
		if f.SetShadowColor then f:SetShadowColor(0, 0, 0, 0.9) end
		return name
	end
	font(Style.FONT.title, 20, Style.GOLD)
	font(Style.FONT.row, 16, Style.PARCHMENT)
	font(Style.FONT.body, 14, { 0.92, 0.90, 0.85, 0.86 })
	font(Style.FONT.caption, 13, Style.CAPTION)
	font(Style.FONT.caps, 13, Style.GOLD)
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
Style.AMBER = { 1, 0.66, 0.26 }

-- WoW's disabled text colour (GRAY_FONT_COLOR), fallback Style.DIM outside the game
function Style.DisabledColor()
	local g = GRAY_FONT_COLOR
	if g and g.r then return g.r, g.g, g.b end
	return Style.DIM[1], Style.DIM[2], Style.DIM[3]
end
local DIM_ALPHA = 0.45
Style.DIM_ALPHA = DIM_ALPHA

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

-- The bark rim's art (tools/art/make_listitem_art.py): a nine-slice, corners 8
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
-- (wow-companion hairlines, 2026-12-06: 24 containers and 24 small frames at fractional steps, inside a scroll frame at the window's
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
-- row's middle to nothing at its ends. Our own art (tools/art/make_lamp_art.py; the player, 2026-12-06,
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
function Style.LampLines(owner)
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
		local line, lift = Style.LampLines(owner)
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
-- A square button of ours under the cursor holds Ember (tools/art/make_glow_art.py; the player, 2026-12-05:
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
-- Shared dim look for any Style.Icon texture: desaturated and dimmed with its hairline greyed in
-- GRAY_FONT_COLOR (used by Style.List's applyRowDim and Style.HeadIndicators).
function Style.IconDim(tex, dim, tint)
	if not tex then return end
	local gr, gg, gb = Style.DisabledColor()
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
