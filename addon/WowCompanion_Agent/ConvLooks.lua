-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one cell each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open cell standing forward;
-- they stand on the chat's border, with room outside each end for the d-pad's
-- glyph. Pure: a look says where every texture and cell goes in a strip W by H
-- with one cell open and one under the mouse; ConvList.lua draws it.
--
-- Looks round 2 (docs/looks.md; ConvTrial.lua shows each as the window's real
-- top): round 1's Now, A Plaques and F Raised, and three of each of A and F.
-- A look may restyle the window's own tabs too (tabs, drawn only by the
-- preview: Window.lua draws the plaques). The window wears C.LOOK.
local C = {}
WC.ConvLooks = C

C.IDLE_GLYPH = 0.6 -- a resting tab's chord, sunk
-- the strip's art over the chat well's top (its turns and its shadow), for a
-- look whose open cell casts its shadow down onto the chat
C.OVER = 6

local CAP = 28 -- the d-pad glyph's room at each end
local NAME_X, CHORD_RIGHT = 10, 24 -- a name's left, a chord's centre from the right
local RUN = 64 -- a vine's art, its length in units

local AGENT = [[Interface\AddOns\WowCompanion_Agent\Art\]]
local SHADOW = [[Interface\Common\ShadowOverlay-]]

-- A piece: { stone, shade } or { color } or { fade, vertical } or { tex, coord
-- (4 or 8), wrapH, wrapV }, at x, y (units down from the strip's top) w by h,
-- in layer/sub; add, alpha.
local function stone(t, which, shade, x, y, w, h, sub, add, alpha)
	t[#t + 1] = { stone = which, shade = shade, x = x, y = y, w = w, h = h,
		layer = "BACKGROUND", sub = sub or 0, add = add, alpha = alpha }
end
local function color(t, rgba, x, y, w, h, sub, add)
	t[#t + 1] = { color = rgba, add = add, x = x, y = y, w = w, h = h, layer = "BACKGROUND", sub = sub or 3 }
end
-- a vine standing at x from y, h long, the rule's art turned a quarter
local function vVine(t, x, y, h, lit)
	local tex = lit and AGENT .. "ConvVine-Rule-Lit" or WC.Style.Vine("Mid")
	local n = h / RUN
	t[#t + 1] = { tex = tex, coord = { 0, 0, n, 0, 0, 1, n, 1 }, wrapH = true,
		x = x - 8, y = y, w = 16, h = h, layer = "BORDER", sub = lit and 2 or 1 }
end
-- the thick vine lying centred on y, from x, w long, its stretch lit or not;
-- ends: its round caps outside x and x + w
local function hThick(t, x, y, w, lit, ends)
	local tex = lit and AGENT .. "ConvVine-RuleThick-Lit" or WC.Style.Vine("ThickMid")
	t[#t + 1] = { tex = tex, coord = { 0, w / RUN, 0, 1 }, wrapH = true,
		x = x, y = y - 8, w = w, h = 16, layer = "BORDER", sub = lit and 2 or 1 }
	if ends then
		t[#t + 1] = { tex = WC.Style.Vine("ThickLeft"), x = x - 32, y = y - 8, w = 32, h = 16, layer = "BORDER", sub = 1 }
		t[#t + 1] = { tex = WC.Style.Vine("ThickRight"), x = x + w, y = y - 8, w = 32, h = 16, layer = "BORDER", sub = 1 }
	end
end
-- Blizzard's shadow overlay inside a cell's side ("Top", "Left")
local function shade(t, side, x, y, w, h, alpha)
	t[#t + 1] = { tex = SHADOW .. side, x = x, y = y, w = w, h = h, layer = "BACKGROUND", sub = 3, alpha = alpha }
end
-- a raised well's cast (WC.Style.Well): a solid line, then a fade, to the
-- right of x (h tall) or below y (w wide)
local function castRight(t, x, y, h)
	color(t, { 0, 0, 0, 0.5 }, x, y, 1, h)
	t[#t + 1] = { fade = { 0, 0, 0, 0.5 }, x = x + 1, y = y, w = 12, h = h, layer = "BACKGROUND", sub = 3 }
end
local function castDown(t, x, y, w)
	color(t, { 0, 0, 0, 0.5 }, x, y, w, 1)
	t[#t + 1] = { fade = { 0, 0, 0, 0.5 }, vertical = true, x = x, y = y + 1, w = w, h = 12, layer = "BACKGROUND", sub = 3 }
end
-- a raised well's faint lit line along its top and left
local function lit(t, x, y, w, h)
	color(t, { 1, 1, 1, 0.08 }, x, y, w, 1, 2, true)
	color(t, { 1, 1, 1, 0.08 }, x, y, 1, h, 2, true)
end
-- a dark edge along a block's top and sides, where it stands on lighter stone
local function edge(t, x, y, w, h)
	local dark = { 0, 0, 0, 0.6 }
	color(t, dark, x, y, w, 1, 4)
	color(t, dark, x, y, 1, h, 4)
	color(t, dark, x + w - 1, y, 1, h, 4)
end
-- the main tabs' plaque (tools/make_tab_art.py, Window.lua's TAB_ART), cut at
-- the rim's line (30 of its 34): its 30 units drawn h tall, its ends kept round
-- (as wide as the art's at that scale), its middle stretched to w
local PLAQUE_V, END_U, END = 30 / 34, 10 / 80, 10
local function plaque(t, kind, x, w, h, sub, add, alpha)
	local tex = WC.Window.LAYOUT.TAB_ART:format(kind)
	local e = END * h / 30
	for _, p in ipairs({ { 0, END_U, x, e }, { END_U, 1 - END_U, x + e, w - 2 * e }, { 1 - END_U, 1, x + w - e, e } }) do
		t[#t + 1] = { tex = tex, coord = { p[1], p[2], 0, PLAQUE_V }, x = p[3], y = 0, w = p[4], h = h,
			layer = "BACKGROUND", sub = sub or 0, add = add, alpha = alpha }
	end
end
-- a plaque's face's middle below its top, at its art's head (Window.lua's 2 or 7 of 30)
local function face(on, h) return (on and 2 or 7) * h / 30 / 2 end

-- The cells: n of them from x0 to x1, gap apart; each { key, x, w, on, hover }
local function cells(W, open, hover, x0, x1, gap)
	x0, x1, gap = x0 or CAP, x1 or W - CAP, gap or 0
	local keys = WC.Conversations.list
	local w = (x1 - x0 - (#keys - 1) * gap) / #keys
	local out = {}
	for i, key in ipairs(keys) do
		out[i] = { key = key, i = i, x = x0 + (i - 1) * (w + gap), w = w, on = key == open, hover = key == hover and key ~= open }
	end
	return out
end
local function row(c, H, dy)
	return { x = c.x, y = 0, w = c.w, h = H, name = NAME_X, chord = c.w - CHORD_RIGHT, dy = dy or 0 }
end

-- The window's own tabs as Window.lua draws them (the plaques), in the
-- window's units from its top left: the pieces, each name's centre, and the
-- shoulder glyphs' anchors (keys: L1's right end, R1's left end)
function C.PlaqueTabs(n, chosen, L)
	local pieces, names = {}, {}
	for i = 1, n do
		local x = L.TABS_X + (i - 1) * L.STEP
		pieces[#pieces + 1] = { tex = L.TAB_ART:format(i == chosen and "Chosen" or "Idle"), x = x, y = -L.PLAQUE_UP,
			w = L.PLAQUE_W, h = L.PLAQUE_H, layer = "BACKGROUND", sub = 0 }
		names[i] = { x + L.PLAQUE_W / 2, -L.TAB_H / 2 - (i == chosen and (L.IDLE_HEAD - L.CHOSEN_HEAD) / 2 or 0) }
	end
	local inset = (L.PLAQUE_W - L.TAB_W) / 2
	return { pieces = pieces, names = names, keys = {
		{ L.TABS_X + inset - L.KEY_GAP, -L.TAB_H / 2 },
		{ L.TABS_X + (n - 1) * L.STEP + inset + L.TAB_W + L.KEY_GAP, -L.TAB_H / 2 } } }
end

-- Each look: { height, desc, lay = (W, H, open, hover) -> { pieces, rows (by
-- key), caps? ({ x, y, w, h } each end) }, tabs? = (n, chosen, L) as PlaqueTabs }
local looks = {}

looks.Now = { height = 28, desc = "As now: the light slate, the open cell lit, vines between.",
	lay = function(W, H, open)
		local pieces, rows = {}, {}
		local cs = cells(W, open)
		vVine(pieces, CAP, 0, H, cs[1].on)
		vVine(pieces, W - CAP, 0, H, cs[#cs].on)
		for i, c in ipairs(cs) do
			stone(pieces, "claude", c.on and 1 or 0.8, c.x, 0, c.w, H)
			if c.on then stone(pieces, "claude", 1, c.x, 0, c.w, H, 1, true, 0.75) end
			if i > 1 then vVine(pieces, c.x, 0, H, c.on or cs[i - 1].on) end
			rows[c.key] = row(c, H)
		end
		return { pieces = pieces, rows = rows }
	end }

-- A, the plaques: the window's own tab in small, one a cell; the open one
-- taller, on the lighter slate, as the main tabs' chosen. Hover: the plaque
-- added over itself, as the main tabs light.
local function plaques(cs, H, rows, pieces)
	for _, c in ipairs(cs) do
		plaque(pieces, c.on and "Chosen" or "Idle", c.x, c.w, H)
		if c.hover then plaque(pieces, "Idle", c.x, c.w, H, 1, true, 0.4) end
		rows[c.key] = row(c, H, face(c.on, H))
	end
end

looks.A = { height = 28, desc = "Round 1's Plaques: the main tabs' plaque stretched over each cell, the open one taller and light.",
	lay = function(W, H, open, hover)
		local pieces, rows = {}, {}
		local cs = cells(W, open, hover)
		for _, c in ipairs(cs) do c.x, c.w = c.x + 1.5, c.w - 3 end
		plaques(cs, H, rows, pieces)
		return { pieces = pieces, rows = rows }
	end }

-- A1, Tier: a smaller tier of the main tabs: shorter plaques, the main tabs'
-- gap between them, the chat a few units higher
looks.A1 = { height = 22, desc = "Tier: a smaller tier of the main tabs, shorter plaques apart by the main tabs' gap; the chat starts higher.",
	lay = function(W, H, open, hover)
		local pieces, rows = {}, {}
		plaques(cells(W, open, hover, CAP, W - CAP, 3), H, rows, pieces)
		return { pieces = pieces, rows = rows }
	end }

-- A2, Rail: the plaques' feet behind a thick vine across the chat's top, as
-- the main tabs' feet run behind the window's rim; the open one's stretch of
-- the rail lit
looks.A2 = { height = 28, desc = "Rail: the plaques tucked behind a thick vine along the chat's top, as the main tabs behind the rim; the open one's stretch lit.",
	lay = function(W, H, open, hover)
		local pieces, rows = {}, {}
		local RAIL = H - 4
		local cs = cells(W, open, hover, CAP, W - CAP, 3)
		hThick(pieces, CAP, RAIL, W - 2 * CAP, false, true)
		for _, c in ipairs(cs) do
			-- the plaque down to the rail's middle, its tuck under the vine
			plaque(pieces, c.on and "Chosen" or "Idle", c.x, c.w, RAIL + 2)
			if c.hover then plaque(pieces, "Idle", c.x, c.w, RAIL + 2, 1, true, 0.4) end
			if c.on then hThick(pieces, c.x - 1.5, RAIL, c.w + 3, true) end
			rows[c.key] = row(c, RAIL - 3, face(c.on, RAIL + 2))
		end
		return { pieces = pieces, rows = rows }
	end }

-- A3, Grid: the main tabs' own plaque at their own size and step, each under
-- a main tab's column, the d-pad's glyphs beside the row's ends as L1's and
-- R1's are beside theirs: the two rows one system, the lower one the
-- conversations'
looks.A3 = { height = 30, desc = "Grid: the main tabs' own plaque, size and step, each under a main tab's column; d-pad glyphs at the row's ends as L1 and R1 are.",
	lay = function(W, H, open, hover)
		local L = WC.Window.LAYOUT
		local pieces, rows = {}, {}
		local x0 = L.TABS_X - (L.RIM + L.GAP)
		local cs = cells(W, open, hover, x0, x0 + #WC.Conversations.list * L.STEP, 0)
		for _, c in ipairs(cs) do
			plaque(pieces, c.on and "Chosen" or "Idle", c.x, L.PLAQUE_W, H)
			if c.hover then plaque(pieces, "Idle", c.x, L.PLAQUE_W, H, 1, true, 0.4) end
			-- the words in the plaque proper (its art is 3 clear each side)
			local r = row({ x = c.x + 3, w = L.PLAQUE_W - 6 }, H, face(c.on, H))
			r.name, r.chord = 7, L.PLAQUE_W - 6 - 21
			rows[c.key] = r
		end
		local first, last = cs[1].x + 1.5 - L.KEY_GAP, cs[#cs].x + L.PLAQUE_W - 1.5 + L.KEY_GAP
		return { pieces = pieces, rows = rows, caps = { { first - 20, 7, 20, H - 7 }, { last, 7, 20, H - 7 } } }
	end }

-- F, raised: the cells sunk in the dark slate; the open one raised out of them
-- as the Settings and Status pages' raised wells are (WC.Style.Well): the light
-- slate, a faint lit line along its top and left, its shadow cast on the cell
-- to its right
looks.F = { height = 28, desc = "Round 1's Raised: the cells sunk in the dark slate, the open one a raised well casting its shadow on the next.",
	lay = function(W, H, open, hover)
		local pieces, rows = {}, {}
		local cs = cells(W, open, hover)
		for i, c in ipairs(cs) do
			if c.on then
				stone(pieces, "claude", 0.95, c.x, 0, c.w, H)
				lit(pieces, c.x, 0, c.w, H)
				if cs[i + 1] then castRight(pieces, c.x + c.w, 0, H) end
			else
				stone(pieces, c.hover and "claude" or "you", c.hover and 0.75 or 0.6, c.x, 0, c.w, H)
				shade(pieces, "Top", c.x, 0, c.w, 12, c.hover and 0.35 or 0.7)
			end
			rows[c.key] = row(c, H)
		end
		return { pieces = pieces, rows = rows }
	end }

-- F1, Lifted: the open cell raised out of the sunk row and standing up above
-- it, casting its shadow right onto the next cell and down onto the chat;
-- grooves between the sunk cells. Hover: half raised, no shadow.
looks.F1 = { height = 28, desc = "Lifted: the open cell stands up out of the sunk row, its shadow on the next cell and down onto the chat; grooves between.",
	lay = function(W, H, open, hover)
		local pieces, rows = {}, {}
		local REST, HALF = 5, 3
		local cs = cells(W, open, hover)
		for i, c in ipairs(cs) do
			local top = c.on and 0 or c.hover and HALF or REST
			if c.on or c.hover then
				stone(pieces, "claude", c.on and 0.95 or 0.75, c.x, top, c.w, H - top)
				lit(pieces, c.x, top, c.w, H - top)
			else
				stone(pieces, "you", 0.6, c.x, top, c.w, H - top)
				shade(pieces, "Top", c.x, top, c.w, 12, 0.7)
			end
			if c.on then
				if cs[i + 1] then castRight(pieces, c.x + c.w, REST, H - REST) end
				castDown(pieces, c.x + 1, H, c.w)
			end
			-- a groove between two cells at rest: a dark line, a lit one after it
			if i > 1 and not c.on and not cs[i - 1].on then
				color(pieces, { 0, 0, 0, 0.55 }, c.x - 1, REST, 1, H - REST, 4)
				color(pieces, { 1, 1, 1, 0.06 }, c.x, REST, 1, H - REST, 4, true)
			end
			rows[c.key] = row(c, H, top / 2)
		end
		return { pieces = pieces, rows = rows }
	end }

-- F2, Ledge: the whole strip a raised ledge of the light slate, casting its
-- shadow down onto the chat; every resting cell a slot sunk into it, the open
-- one the ledge itself, unsunk and lit. Hover: the slot's shadow half.
looks.F2 = { height = 28, desc = "Ledge: the strip a raised ledge casting onto the chat, the resting cells slots sunk in it, the open one the ledge itself, lit.",
	lay = function(W, H, open, hover)
		local pieces, rows = {}, {}
		local IN = 3
		stone(pieces, "claude", 0.8, CAP, 0, W - 2 * CAP, H)
		lit(pieces, CAP, 0, W - 2 * CAP, H)
		castDown(pieces, CAP + 1, H, W - 2 * CAP)
		for _, c in ipairs(cells(W, open, hover)) do
			if c.on then
				stone(pieces, "claude", 1, c.x, 0, c.w, H, 1, true, 0.2)
			else
				local x, y, w, h = c.x + IN, IN, c.w - 2 * IN, H - 2 * IN
				stone(pieces, c.hover and "claude" or "you", c.hover and 0.7 or 0.65, x, y, w, h, 1)
				shade(pieces, "Top", x, y, w, 10, c.hover and 0.35 or 0.7)
				shade(pieces, "Left", x, y, 10, h, c.hover and 0.35 or 0.7)
				-- the slot's far lip catching the light
				color(pieces, { 1, 1, 1, 0.07 }, x, y + h, w, 1, 4, true)
				color(pieces, { 1, 1, 1, 0.07 }, x + w, y, 1, h, 4, true)
			end
			rows[c.key] = row(c, H)
		end
		return { pieces = pieces, rows = rows }
	end }

-- F3, One system: the main tabs drawn in the raised language too (the pair
-- restyles Window.lua's tabs): every tab a block of stone, the resting ones
-- the dark slate sunk under its top shadow, the chosen one raised on the light
-- slate, standing taller and casting on the next; the conversations the same
-- blocks a tier smaller, the main tabs' gap between them.
local function block(t, x, top, w, foot, on, hover, nextTop)
	local h = foot - top
	if on then
		stone(t, "claude", 0.95, x, top, w, h)
		lit(t, x, top, w, h)
		if nextTop then castRight(t, x + w, nextTop, foot - nextTop) end
	else
		stone(t, hover and "claude" or "you", hover and 0.75 or 0.7, x, top, w, h)
		shade(t, "Top", x, top, w, 10, hover and 0.35 or 0.7)
	end
	edge(t, x, top, w, h)
end
looks.F3 = { height = 26, desc = "One system (restyles the main tabs): every tab a stone block, the chosen raised and casting on the next; conversations the same, smaller.",
	lay = function(W, H, open, hover)
		local pieces, rows = {}, {}
		local REST = 5
		local cs = cells(W, open, hover, CAP, W - CAP, 3)
		for i, c in ipairs(cs) do
			local top = c.on and 0 or REST
			block(pieces, c.x, top, c.w, H, c.on, c.hover, cs[i + 1] and REST)
			rows[c.key] = row(c, H, top / 2)
		end
		return { pieces = pieces, rows = rows }
	end,
	tabs = function(n, chosen, L)
		local lay = C.PlaqueTabs(n, chosen, L)
		local pieces = {}
		for i = 1, n do
			local x = L.TABS_X + 3 + (i - 1) * L.STEP
			local top = -(L.PLAQUE_UP - (i == chosen and L.CHOSEN_HEAD or L.IDLE_HEAD))
			block(pieces, x, top, L.STEP - 6, L.PLAQUE_H - L.PLAQUE_UP, i == chosen, false,
				i < n and -(L.PLAQUE_UP - L.IDLE_HEAD))
		end
		lay.pieces = pieces
		return lay
	end }

C.LOOKS = looks
-- the preview's pages, each beside round 1's Now
C.PAGES = { { "Now", "A", "A1", "A2", "A3" }, { "Now", "F", "F1", "F2", "F3" } }
-- the look the window wears: the pick goes here
C.LOOK = "Now"
C.HEIGHT = looks[C.LOOK].height -- the strip

function C.Lay(W, H, open, hover, look)
	local lay = looks[look or C.LOOK].lay(W, H, open, hover)
	lay.caps = lay.caps or { { 0, 0, CAP, H }, { W - CAP, 0, CAP, H } }
	return lay
end
