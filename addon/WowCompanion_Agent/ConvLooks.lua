-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one cell each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open cell standing forward;
-- they stand on the chat's border, with room outside each end for the d-pad's
-- glyph. Pure: a look says where every texture and cell goes in a strip W by H
-- with one cell open and one under the mouse; ConvList.lua draws it.
--
-- Looks round 1 (docs/looks.md; ConvTrial.lua shows them side by side): Now and
-- A to F. The window wears C.LOOK.
local C = {}
WC.ConvLooks = C

C.HEIGHT = 28 -- the strip
C.IDLE_GLYPH = 0.6 -- a resting tab's chord, sunk

local CAP = 28 -- the d-pad glyph's room at each end
local NAME_X, CHORD_RIGHT = 10, 24 -- a name's left, a chord's centre from the right
local RUN = 64 -- a vine's art, its length in units

local AGENT = [[Interface\AddOns\WowCompanion_Agent\Art\]]
local SHADOW = [[Interface\Common\ShadowOverlay-]]

-- A piece: { stone, shade } or { tex, coord (4 or 8), wrapH, wrapV }, at x, y
-- (units down from the strip's top) w by h, in layer/sub; add, alpha.
local function stone(t, which, shade, x, y, w, h, sub, add, alpha)
	t[#t + 1] = { stone = which, shade = shade, x = x, y = y, w = w, h = h,
		layer = "BACKGROUND", sub = sub or 0, add = add, alpha = alpha }
end
-- a vine standing at x from y, h long, the rule's art turned a quarter
local function vVine(t, x, y, h, thick, lit, alpha)
	local tex = lit and AGENT .. (thick and "ConvVine-RuleThick-Lit" or "ConvVine-Rule-Lit")
		or WC.Style.Vine((thick and "Thick" or "") .. "Mid")
	local n = h / RUN
	t[#t + 1] = { tex = tex, coord = { 0, 0, n, 0, 0, 1, n, 1 }, wrapH = true,
		x = x - 8, y = y, w = 16, h = h, layer = "BORDER", sub = lit and 2 or 1, alpha = alpha }
end
-- a vine lying centred on y, from x, w long
local function hVine(t, x, y, w, thick, lit, alpha)
	local tex = lit and AGENT .. (thick and "ConvVine-RuleThick-Lit" or "ConvVine-Rule-Lit")
		or WC.Style.Vine((thick and "Thick" or "") .. "Mid")
	t[#t + 1] = { tex = tex, coord = { 0, w / RUN, 0, 1 }, wrapH = true,
		x = x, y = y - 8, w = w, h = 16, layer = "BORDER", sub = lit and 2 or 1, alpha = alpha }
end
-- Blizzard's shadow overlay inside a cell's side ("Top", "Left", "Right")
local function shade(t, side, x, y, w, h, alpha)
	t[#t + 1] = { tex = SHADOW .. side, x = x, y = y, w = w, h = h, layer = "BACKGROUND", sub = 3, alpha = alpha }
end
-- the window's raised well's cast (WC.Style.Well): a solid line, then a fade
local function cast(t, x, y, h)
	t[#t + 1] = { color = { 0, 0, 0, 0.5 }, x = x, y = y, w = 1, h = h, layer = "BACKGROUND", sub = 3 }
	t[#t + 1] = { fade = { 0, 0, 0, 0.5 }, x = x + 1, y = y, w = 12, h = h, layer = "BACKGROUND", sub = 3 }
end
-- the main tabs' plaque (tools/make_tab_art.py, Window.lua's TAB_ART), cut at
-- the rim's line (30 of its 34) and stretched between its ends
local TAB = AGENT .. "Tab-%s-3"
local PLAQUE_V, END_U, END = 30 / 34, 10 / 80, 10
local function plaque(t, kind, x, w, h, sub, add, alpha)
	local tex = TAB:format(kind)
	for _, p in ipairs({ { 0, END_U, x, END }, { END_U, 1 - END_U, x + END, w - 2 * END }, { 1 - END_U, 1, x + w - END, END } }) do
		t[#t + 1] = { tex = tex, coord = { p[1], p[2], 0, PLAQUE_V }, x = p[3], y = 0, w = p[4], h = h,
			layer = "BACKGROUND", sub = sub or 0, add = add, alpha = alpha }
	end
end

-- The cells: n of them between the caps; each { key, x, w, on, hover }
local function cells(W, open, hover)
	local keys = WC.Conversations.list
	local w = (W - 2 * CAP) / #keys
	local out = {}
	for i, key in ipairs(keys) do
		out[i] = { key = key, i = i, x = CAP + (i - 1) * w, w = w, on = key == open, hover = key == hover and key ~= open }
	end
	return out, w
end
local function row(c, H, dy)
	return { x = c.x, y = 0, w = c.w, h = H, name = NAME_X, chord = c.w - CHORD_RIGHT, dy = dy or 0 }
end

-- Each look: (W, H, open, hover) -> { pieces, rows (by key), caps ({ x, y, w, h } each end) }
local LOOKS = {}

-- Now: the light stone, the open cell lit, vines between (the look of 2026-11-23)
function LOOKS.Now(W, H, open)
	local pieces, rows = {}, {}
	local cs = cells(W, open)
	vVine(pieces, CAP, 0, H, false, cs[1].on)
	vVine(pieces, W - CAP, 0, H, false, cs[#cs].on)
	for i, c in ipairs(cs) do
		stone(pieces, "claude", c.on and 1 or 0.8, c.x, 0, c.w, H)
		if c.on then stone(pieces, "claude", 1, c.x, 0, c.w, H, 1, true, 0.75) end
		if i > 1 then vVine(pieces, c.x, 0, H, false, c.on or cs[i - 1].on) end
		rows[c.key] = row(c, H)
	end
	return { pieces = pieces, rows = rows }
end

-- A, Plaques: the window's own tabs in small, one plaque each standing on the
-- chat's border; the open one taller, on the lighter slate, as the main tabs'
-- chosen. Hover: the plaque added over itself, as the main tabs light.
function LOOKS.A(W, H, open, hover)
	local pieces, rows = {}, {}
	for _, c in ipairs((cells(W, open, hover))) do
		local x, w = c.x + 1.5, c.w - 3
		plaque(pieces, c.on and "Chosen" or "Idle", x, w, H)
		if c.hover then plaque(pieces, "Idle", x, w, H, 1, true, 0.4) end
		-- the name in the plaque's face: its head 2 (chosen) or 7 down of 30
		rows[c.key] = row(c, H, (c.on and 2 or 7) * H / 30 / 2)
	end
	return { pieces = pieces, rows = rows }
end

-- B, Sunk: every cell a sunk slot of the dark slate, the window's top shadow
-- inside it; the open cell filled to the brim with the light slate, lit, no
-- shadow, its vines lit. Hover: the light slate showing, the shadow half.
function LOOKS.B(W, H, open, hover)
	local pieces, rows = {}, {}
	local cs = cells(W, open, hover)
	vVine(pieces, CAP, 0, H, false, cs[1].on)
	vVine(pieces, W - CAP, 0, H, false, cs[#cs].on)
	for i, c in ipairs(cs) do
		if c.on then
			stone(pieces, "claude", 1, c.x, 0, c.w, H)
			stone(pieces, "claude", 1, c.x, 0, c.w, H, 1, true, 0.5)
		elseif c.hover then
			stone(pieces, "claude", 0.7, c.x, 0, c.w, H)
			shade(pieces, "Top", c.x, 0, c.w, 12, 0.35)
		else
			stone(pieces, "you", 0.85, c.x, 0, c.w, H)
			shade(pieces, "Top", c.x, 0, c.w, 12, 0.7)
			shade(pieces, "Left", c.x, 0, 12, H, 0.7)
		end
		if i > 1 then vVine(pieces, c.x, 0, H, false, c.on or cs[i - 1].on) end
		rows[c.key] = row(c, H)
	end
	return { pieces = pieces, rows = rows }
end

-- C, Plate: no cells, the names on the window's own stone; the open one a
-- plate of the light slate between two lit vines, as the Loot tab's views
-- (WC.Style.ChoiceRow). Hover: the plate faint, its vines unlit.
function LOOKS.C(W, H, open, hover)
	local pieces, rows = {}, {}
	local T, B = 5, H - 5
	for _, c in ipairs((cells(W, open, hover))) do
		if c.on or c.hover then
			stone(pieces, "claude", c.on and 1 or 0.8, c.x, T, c.w, B - T, 0, nil, c.on and 1 or 0.6)
			hVine(pieces, c.x, T, c.w, false, c.on, c.on and 1 or 0.7)
			hVine(pieces, c.x, B, c.w, false, c.on, c.on and 1 or 0.7)
		end
		rows[c.key] = row(c, H)
	end
	return { pieces = pieces, rows = rows }
end

-- D, Rail: a thick vine along the strip's foot, the cells over it on the
-- window's stone, medium vines between them standing on it; the open cell the
-- light slate, its stretch of the rail and its vines lit. Hover: the light
-- slate, faint.
function LOOKS.D(W, H, open, hover)
	local pieces, rows = {}, {}
	local cs = cells(W, open, hover)
	local RAIL = H - 5
	hVine(pieces, CAP - 8, RAIL, W - 2 * CAP + 16, true)
	vVine(pieces, CAP, 0, RAIL, false, cs[1].on)
	vVine(pieces, W - CAP, 0, RAIL, false, cs[#cs].on)
	for i, c in ipairs(cs) do
		if c.on then
			stone(pieces, "claude", 1, c.x, 0, c.w, RAIL)
			stone(pieces, "claude", 1, c.x, 0, c.w, RAIL, 1, true, 0.4)
			hVine(pieces, c.x, RAIL, c.w, true, true)
		elseif c.hover then
			stone(pieces, "claude", 0.75, c.x, 0, c.w, RAIL, 0, nil, 0.6)
		end
		if i > 1 then vVine(pieces, c.x, 0, RAIL, false, c.on or cs[i - 1].on) end
		rows[c.key] = row(c, H, -2)
	end
	return { pieces = pieces, rows = rows }
end

-- E, Step: every cell the light slate, darker; the open one steps up out of
-- the row into the gap under the title rule, at full light, its vines lit the
-- whole height, as the main tabs' chosen stands tallest. Hover: a half step.
function LOOKS.E(W, H, open, hover)
	local pieces, rows = {}, {}
	local cs = cells(W, open, hover)
	local REST, UP, HALF = 6, -5, 2
	local function top(c) return c and (c.on and UP or c.hover and HALF or REST) or REST end
	for i, c in ipairs(cs) do
		local y = top(c)
		stone(pieces, "claude", c.on and 1 or c.hover and 0.85 or 0.65, c.x, y, c.w, H - y)
		if c.on then stone(pieces, "claude", 1, c.x, y, c.w, H - y, 1, true, 0.5) end
		-- each vine as tall as the taller cell beside it
		local left = math.min(y, top(cs[i - 1]))
		vVine(pieces, c.x, left, H - left, false, c.on or (cs[i - 1] and cs[i - 1].on))
		if i == #cs then vVine(pieces, c.x + c.w, y, H - y, false, c.on) end
		rows[c.key] = row(c, H, y / 2)
	end
	return { pieces = pieces, rows = rows }
end

-- F, Raised: the cells sunk in the dark slate; the open one raised out of
-- them as the Settings and Status pages' raised wells are (WC.Style.Well):
-- the light slate, a faint lit line along its top and left, its shadow cast on
-- the cell to its right. Hover: the light slate, not raised.
function LOOKS.F(W, H, open, hover)
	local pieces, rows = {}, {}
	local cs = cells(W, open, hover)
	for i, c in ipairs(cs) do
		if c.on then
			stone(pieces, "claude", 0.95, c.x, 0, c.w, H)
			pieces[#pieces + 1] = { color = { 1, 1, 1, 0.08 }, add = true, x = c.x, y = 0, w = c.w, h = 1, layer = "BACKGROUND", sub = 2 }
			pieces[#pieces + 1] = { color = { 1, 1, 1, 0.08 }, add = true, x = c.x, y = 0, w = 1, h = H, layer = "BACKGROUND", sub = 2 }
			if cs[i + 1] then cast(pieces, c.x + c.w, 0, H) end
		else
			stone(pieces, c.hover and "claude" or "you", c.hover and 0.75 or 0.6, c.x, 0, c.w, H)
			shade(pieces, "Top", c.x, 0, c.w, 12, c.hover and 0.35 or 0.7)
		end
		rows[c.key] = row(c, H)
	end
	return { pieces = pieces, rows = rows }
end

C.LOOKS = LOOKS
C.ORDER = { "Now", "A", "B", "C", "D", "E", "F" }
C.NAMES = { Now = "Now", A = "Plaques", B = "Sunk", C = "Plate", D = "Rail", E = "Step", F = "Raised" }
-- the look the window wears: the pick goes here
C.LOOK = "Now"

-- the caps' places, the same in every look
function C.Caps(W, H) return { { 0, 0, CAP, H }, { W - CAP, 0, CAP, H } } end
function C.Lay(W, H, open, hover, look)
	local lay = LOOKS[look or C.LOOK](W, H, open, hover)
	lay.caps = C.Caps(W, H)
	return lay
end
