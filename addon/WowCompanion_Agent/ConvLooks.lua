-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one tab each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open one standing forward;
-- they stand on the chat's border, with room outside each end for the d-pad's
-- glyph. Pure: a look says where every texture and tab goes in a strip W by H
-- with one tab open and one under the mouse; ConvList.lua draws it.
--
-- Looks round 5 (docs/looks.md; ConvTrial.lua shows each as the window's real
-- top): no rim round any tab, every tab the same shape, light and shade on the
-- window's own stone (tools/make_convtab_art.py), each tab one texture the game
-- slices, so nothing is drawn where two pieces meet; and the game's own chat
-- tabs. The window wears C.LOOK.
local C = {}
WC.ConvLooks = C

C.IDLE_GLYPH = 0.6 -- a resting tab's chord, sunk
-- the strip's art over the chat well's top
C.OVER = 6

local CAP = 28 -- the d-pad glyph's room at each end
local NAME_X, CHORD_RIGHT = 10, 24 -- a name's left, a chord's centre from the right
local RUN = 64 -- a vine's art, its length in units

local AGENT = [[Interface\AddOns\WowCompanion_Agent\Art\]]
-- tools/make_convtab_art.py's textures and their slice margins (texels, drawn
-- as units: left, top, right, bottom)
local ART = AGENT .. "ConvTab-%s-2"
local SLICE = { Slab = { 6, 6, 6, 1 }, Shadow = { 10, 10, 10, 1 } }
local CHAT_TAB = [[Interface\ChatFrame\ChatFrameTab-]]

-- A piece: { stone, shade } or { tex, coord, wrapH, slice, rgb } at x, y
-- (units down from the strip's top) w by h, in layer/sub; add, alpha.
local function stone(t, which, shade, x, y, w, h, layer, sub, add, alpha)
	t[#t + 1] = { stone = which, shade = shade, x = x, y = y, w = w, h = h,
		layer = layer or "BACKGROUND", sub = sub or 0, add = add, alpha = alpha }
end
-- one of make_convtab_art.py's textures, sliced; rgb tints it
local function art(t, name, x, y, w, h, rgb, alpha, add, sub)
	t[#t + 1] = { tex = ART:format(name), slice = SLICE[name], rgb = rgb, alpha = alpha, add = add,
		x = x, y = y, w = w, h = h, layer = "BACKGROUND", sub = sub or 0 }
end
-- a vine standing at x from y, h long, the rule's art turned a quarter
local function vVine(t, x, y, h, lit)
	local tex = lit and AGENT .. "ConvVine-Rule-Lit" or WC.Style.Vine("Mid")
	local n = h / RUN
	t[#t + 1] = { tex = tex, coord = { 0, 0, n, 0, 0, 1, n, 1 }, wrapH = true,
		x = x - 8, y = y, w = 16, h = h, layer = "BORDER", sub = lit and 2 or 1 }
end

-- The tabs' places: one from x0 on for each conversation, gap apart; each
-- { key, i, x, w, on, hover, down (the mouse button held on it) }, all alike
-- across the strip, or, given each name's width (widths, by key), each as wide
-- as its name and chord need, from the left, all narrowed alike when they
-- would not fit
local function cells(W, open, hover, gap, widths, down)
	local keys = WC.Conversations.list
	local room = W - 2 * CAP - (#keys - 1) * gap
	local ws, total = {}, 0
	for i, key in ipairs(keys) do
		ws[i] = widths and NAME_X + (widths[key] or 0) + 2 * CHORD_RIGHT or room / #keys
		total = total + ws[i]
	end
	local k = math.min(1, room / total)
	local out, x = {}, CAP
	for i, key in ipairs(keys) do
		local over = key == hover and key ~= open
		out[i] = { key = key, i = i, x = x, w = ws[i] * k, on = key == open, hover = over, down = over and down }
		x = x + ws[i] * k + gap
	end
	return out
end
-- a tab's words: its name and chord in its cell, dy down, alpha for a dimmed one
local function row(c, H, dy, alpha)
	return { x = c.x, y = 0, w = c.w, h = H, name = NAME_X, chord = c.w - CHORD_RIGHT, dy = dy or 0, alpha = alpha }
end

-- Each look: { height, desc, lay = (W, H, open, hover, widths, down) -> {
-- pieces, rows (by key) } }
local looks = {}

looks.Now = { height = 28, desc = "As now: the light slate, the open cell lit, vines between.",
	lay = function(W, H, open)
		local pieces, rows = {}, {}
		local cs = cells(W, open, nil, 0)
		vVine(pieces, CAP, 0, H, cs[1].on)
		vVine(pieces, W - CAP, 0, H, cs[#cs].on)
		for i, c in ipairs(cs) do
			stone(pieces, "claude", c.on and 1 or 0.8, c.x, 0, c.w, H)
			if c.on then stone(pieces, "claude", 1, c.x, 0, c.w, H, "BACKGROUND", 1, true, 0.75) end
			if i > 1 then vVine(pieces, c.x, 0, H, c.on or cs[i - 1].on) end
			rows[c.key] = row(c, H)
		end
		return { pieces = pieces, rows = rows }
	end }

-- Light and shade: every tab the one slab, on the window's stone, its foot on
-- the chat's border. The open one is lit (the slab added as light) and stands
-- full height; the others are the slab as shade, set back (rest lower), their
-- words dimmed; hover lifts one by lift and lightens it, and held down it
-- sinks back, lit. o: rest, lift, light
-- (the open one's), dark (the others'), words, raised (a cast shadow under
-- each: the open one's deeper), byName (each tab as wide as its name), gap.
local function slabs(o)
	return function(W, H, open, hover, widths, down)
		local pieces, rows = {}, {}
		for _, c in ipairs(cells(W, open, hover, o.gap or 4, o.byName and widths, down)) do
			local top = c.on and 0 or o.rest - (c.hover and not c.down and o.lift or 0)
			if o.raised then
				local s = c.on and 0.7 or 0.35
				art(pieces, "Shadow", c.x - 6, top - 3 + (c.on and 2 or 1), c.w + 12, H - top + 3, { 0, 0, 0 }, s, false, 0)
			end
			if c.on then
				art(pieces, "Slab", c.x, top, c.w, H - top, { 1, 1, 1 }, o.light, true, 2)
			else
				art(pieces, "Slab", c.x, top, c.w, H - top, { 0, 0, 0 }, o.dark * (c.hover and 0.6 or 1), false, 1)
			end
			rows[c.key] = row(c, H, top / 2, not c.on and not c.hover and o.words or nil)
		end
		return { pieces = pieces, rows = rows }
	end
end

looks.J1 = { height = 28, desc = "Light and shade: every tab the same soft slab on the window's stone, no rim; the open one lit and full height, the others shaded and set back 5, their words dimmed.",
	lay = slabs({ rest = 5, lift = 3, light = 0.16, dark = 0.45, words = 0.75 }) }
looks.J2 = { height = 28, desc = "Raised: J1 with each slab casting a soft shadow, the open one's deeper, the others set back 8.",
	lay = slabs({ rest = 8, lift = 3, light = 0.2, dark = 0.35, words = 0.75, raised = true }) }
looks.J3 = { height = 28, desc = "By name: J1, each tab as wide as its name and chord, from the left.",
	lay = slabs({ rest = 5, lift = 3, light = 0.16, dark = 0.45, words = 0.75, byName = true, gap = 6 }) }

-- The game's own chat tabs (FloatingChatFrame.xml's ChatTabArtTemplate): its
-- soft dark tab for every conversation, its selected glow added on the open
-- one, its highlight under the mouse (gone while held). Three pieces each, as
-- the game draws them.
local CHAT_END = 16 -- the art's side columns' width (32 texels at its size)
local function chatTab(t, prefix, x, y, w, h, add, alpha, sub)
	for _, p in ipairs({ { "Left", x, CHAT_END }, { "Mid", x + CHAT_END, w - 2 * CHAT_END }, { "Right", x + w - CHAT_END, CHAT_END } }) do
		t[#t + 1] = { tex = CHAT_TAB .. prefix .. p[1], x = p[2], y = y, w = p[3], h = h,
			layer = "BACKGROUND", sub = sub, add = add, alpha = alpha }
	end
end
looks.J4 = { height = 28, desc = "The game's own chat tabs: its soft dark tab for every conversation, its selected glow on the open one, its highlight under the mouse.",
	lay = function(W, H, open, hover, _, down)
		local pieces, rows = {}, {}
		for _, c in ipairs(cells(W, open, hover, 2, nil, down)) do
			chatTab(pieces, "BG", c.x, 0, c.w, H, false, 1, 0)
			if c.on then chatTab(pieces, "Selected", c.x, 0, c.w, H, true, 1, 1) end
			if c.hover and not c.down then chatTab(pieces, "Highlight", c.x, 0, c.w, H, true, 1, 1) end
			rows[c.key] = row(c, H, 2)
		end
		return { pieces = pieces, rows = rows }
	end }

-- Light only: no tab drawn; the open name lies in a soft pool of light, the
-- others dimmed; hover a fainter pool, held fainter still.
looks.J5 = { height = 28, desc = "Light only: no tab drawn; the open name in a soft pool of warm light, the others dimmed, hover a fainter pool.",
	lay = function(W, H, open, hover, _, down)
		local pieces, rows = {}, {}
		for _, c in ipairs(cells(W, open, hover, 4, nil, down)) do
			if c.on or c.hover then
				pieces[#pieces + 1] = { tex = ART:format("Pool"), rgb = { 1, 0.92, 0.75 }, add = true,
					alpha = c.on and 0.45 or c.down and 0.1 or 0.2, x = c.x, y = 0, w = c.w, h = H, layer = "BACKGROUND", sub = 0 }
			end
			rows[c.key] = row(c, H, 0, not c.on and not c.hover and 0.7 or nil)
		end
		return { pieces = pieces, rows = rows }
	end }

C.LOOKS = looks
-- the preview's pages
C.PAGES = { { "Now", "J1", "J2", "J3" }, { "Now", "J4", "J5" } }
-- the look the window wears: the pick goes here
C.LOOK = "Now"
C.HEIGHT = looks[C.LOOK].height -- the strip

-- widths: each name's width, by key (for a look whose tabs fit their names);
-- down: the hovered tab held
function C.Lay(W, H, open, hover, widths, look, down)
	local lay = looks[look or C.LOOK].lay(W, H, open, hover, widths, down)
	lay.caps = { { 0, 0, CAP, H }, { W - CAP, 0, CAP, H } }
	return lay
end
