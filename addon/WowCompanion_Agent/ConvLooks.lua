-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one cell each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open cell standing forward;
-- they stand on the chat's border, with room outside each end for the d-pad's
-- glyph. Pure: a look says where every texture and cell goes in a strip W by H
-- with one cell open and one under the mouse; ConvList.lua draws it.
--
-- Looks round 3 (docs/looks.md; ConvTrial.lua shows each as the window's real
-- top): Now and round 2's F1 and F2 to compare, and G1..G6, the open tab and
-- the border it stands on one piece. A look may restyle the window's own tabs
-- too (tabs, drawn only by the preview: Window.lua draws the plaques). The
-- window wears C.LOOK.
local C = {}
WC.ConvLooks = C

C.IDLE_GLYPH = 0.6 -- a resting tab's chord, sunk
-- the strip's art over the chat well's top (its border, its turns and its
-- shadow), for a look whose open cell casts down onto the chat or joins its border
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
-- the main tabs' idle plaque (tools/make_tab_art.py, Window.lua's TAB_ART), cut
-- at the rim's line (30 of its 34), its head at top and its foot's tuck at
-- foot: its ends kept round (as wide as the art's at that scale), its middle
-- stretched to w
local PLAQUE_V, END_U, END, HEAD = 30 / 34, 10 / 80, 10, 7 / 30
local function plaque(t, x, w, top, foot, add, alpha)
	local y = (top - HEAD * foot) / (1 - HEAD) -- the art's top, its head at top
	local h = foot - y
	local tex = WC.Window.LAYOUT.TAB_ART:format("Idle")
	local e = END * h / 30
	for _, p in ipairs({ { 0, END_U, x, e }, { END_U, 1 - END_U, x + e, w - 2 * e }, { 1 - END_U, 1, x + w - e, e } }) do
		t[#t + 1] = { tex = tex, coord = { p[1], p[2], 0, PLAQUE_V }, x = p[3], y = y, w = p[4], h = h,
			layer = "BACKGROUND", sub = add and 1 or 0, add = add, alpha = alpha }
	end
end

-- A joined tab (tools/make_convtab_art.py, its sets): the border running up
-- round the open tab, its feet bent into the border by a fillet, drawn in three
-- columns (its left join, the run stretched across the tab, its right join)
-- from fillet + 3 outside each side. Each set: { rise, fillet, corner }, and
-- its border: the chat well's rim (the art down to the well's top shadow's
-- end; the tab's face is the well's floor, the look's stone) or the window's
-- (the art down to the title rule's foot; its face the title band, in the art).
local JOIN_ART = AGENT .. "JoinTab-%s-%s-1"
local LIP_END = 16.3 -- the chat's top shadow's reach (make_frame_art.py's LIP)
local JOINS = { Fillet = { 28, 4, 3 }, Low = { 20, 3, 2.5 }, Elbow = { 28, 8, 4 }, Mitre = { 28, 1.2, 1.2 },
	Frame = { 26, 5, 4.5, frame = true } }
-- the art for set between xa and xb, the tab's top at top; returns how far
-- outside each side the art reaches
local function join(t, set, xa, xb, top)
	local L, j = WC.Window.LAYOUT, JOINS[set]
	local rise, fillet, corner = j[1], j[2], j[3]
	local side = fillet + 3
	local inner = j.frame and L.RIM + corner + 2 or math.max(L.INSET, corner) + 1
	local h = j.frame and rise + 1 + L.RULE_FOOT or rise + L.INSET + LIP_END + 1
	for _, p in ipairs({ { "Left", xa - side, side + inner }, { "Run", xa + inner, xb - xa - 2 * inner },
		{ "Right", xb - inner, inner + side } }) do
		t[#t + 1] = { tex = JOIN_ART:format(set, p[1]), x = p[2], y = top - 1, w = p[3], h = h, layer = "BORDER", sub = 1 }
	end
	return side
end

-- The cells: n of them from x0 to x1, gap apart; each { key, x, w, on, hover }
-- (the open one wide shares to the others' one)
local function cells(W, open, hover, x0, x1, gap, wide)
	x0, x1, gap, wide = x0 or CAP, x1 or W - CAP, gap or 0, wide or 1
	local keys = WC.Conversations.list
	local w = (x1 - x0 - (#keys - 1) * gap) / (#keys + wide - 1)
	local out, x = {}, x0
	for i, key in ipairs(keys) do
		local on = key == open
		local cw = on and w * wide or w
		out[i] = { key = key, i = i, x = x, w = cw, on = on, hover = key == hover and not on }
		x = x + cw + gap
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
-- key), lip? (where the chat's top shadow starts) }, tabs? = (n, chosen, L) as
-- PlaqueTabs, with over: pieces drawn over the window's rim }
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

-- G, joined (round 3): the open tab and the chat well's border one piece, as
-- a folder's tab: the well's rim runs up its sides and across its top, its
-- feet bend into the rim, and its face is the well's floor, with no edge
-- between: the well rising. The resting tabs stand behind the rim, which
-- passes unbroken in front of them. Hover: a resting tab lifts toward the
-- rim, unjoined. The well's top shadow follows the outline: the joins carry
-- it, the look draws it left of them, and the window's own (Window.lua's lip)
-- starts right of them (lay.lip).
-- o: set (JOINS), rest (a resting tab's top), lift (its hover), resting
-- (draws a resting tab), wide (the open cell's share), cast (on the next)
local function joined(o)
	return function(W, H, open, hover)
		local INSET = WC.Window.LAYOUT.INSET
		local pieces, rows, lip = {}, {}, nil
		for _, c in ipairs(cells(W, open, hover, CAP, W - CAP, 4, o.wide)) do
			local top = c.on and H - JOINS[o.set][1] or o.rest - (c.hover and o.lift or 0)
			if c.on then
				stone(pieces, "you", 1, c.x, top, c.w, H + INSET - top, 2)
				local side = join(pieces, o.set, c.x, c.x + c.w, top)
				shade(pieces, "Top", INSET, H + INSET, c.x - side - INSET, 24, 1)
				lip = c.x + c.w + side
				if o.cast then castRight(pieces, c.x + c.w, top + 4, H - top - 4) end
			else
				o.resting(pieces, c, top, H)
			end
			rows[c.key] = row(c, H, top / 2)
		end
		return { pieces = pieces, rows = rows, lip = lip }
	end
end
-- resting tabs: the main tabs' idle plaque in small, its foot tucked behind the rim
local function plaques(t, c, top, H)
	plaque(t, c.x, c.w, top, H)
	if c.hover then plaque(t, c.x, c.w, top, H, true, 0.4) end
end
-- slots: the dark slate sunk in the panel, shaded under its top, darker at
-- its foot where it runs behind the rim
local function slots(t, c, top, H)
	stone(t, "you", c.hover and 0.75 or 0.6, c.x, top, c.w, H - top)
	shade(t, "Top", c.x, top, c.w, 10, c.hover and 0.35 or 0.7)
	shade(t, "Bottom", c.x, H - 8, c.w, 8, 0.6)
end
-- bare: no tab at all, the names on the panel, a groove before each but the first
local function bare(t, c, top, H)
	if c.hover then stone(t, "you", 0.8, c.x, top, c.w, H - top, 1, true, 0.25) end
	if c.i > 1 then
		color(t, { 0, 0, 0, 0.5 }, c.x - 2.5, top + 2, 1, H - top - 2, 1)
		color(t, { 1, 1, 1, 0.05 }, c.x - 1.5, top + 2, 1, H - top - 2, 1, true)
	end
end

looks.G1 = { height = 28, desc = "Folder: the chat well's rim runs up round the open tab and across its top, fillet feet, its face the chat's floor; resting tabs the main tabs' plaque, feet behind the rim.",
	lay = joined({ set = "Fillet", rest = 7, lift = 2, resting = plaques }) }
looks.G2 = { height = 28, desc = "Low: the open tab rises two thirds of the strip, small fillets; resting tabs dark slots sunk in the panel, their feet behind the rim.",
	lay = joined({ set = "Low", rest = 12, lift = 2, resting = slots }) }
looks.G3 = { height = 28, desc = "Elbow: the rim bends up by a wide elbow (as the conversation menu's drawer joins the window), the open tab casting its shadow on the next plaque.",
	lay = joined({ set = "Elbow", rest = 7, lift = 2, resting = plaques, cast = true }) }
looks.G4 = { height = 28, desc = "Mitre: tight joins, the well's own corner turned; resting tabs bare names on the panel, a groove between.",
	lay = joined({ set = "Mitre", rest = 7, lift = 2, resting = bare }) }
looks.G5 = { height = 28, desc = "Wide: G1 with the open tab half as wide again as the rest, its name and chord never cramped.",
	lay = joined({ set = "Fillet", rest = 7, lift = 2, resting = plaques, wide = 1.5 }) }
-- G6, the pair: G1, and the chosen main tab joined to the window's rim the
-- same way (its face the title band rising, the rim round it; the idle ones
-- the plaques behind the rim, as now)
looks.G6 = { height = 28, desc = "Pair (main tabs too): G1, and the chosen main tab the window's rim rising round the title band, joined as the conversation tab is.",
	lay = looks.G1.lay,
	tabs = function(n, chosen, L)
		local lay = C.PlaqueTabs(n, chosen, L)
		table.remove(lay.pieces, chosen)
		local rise = JOINS.Frame[1]
		local xa = L.TABS_X + (chosen - 1) * L.STEP + 3 -- the plaque's own sides (3 to 77 of its piece)
		lay.over = {}
		join(lay.over, "Frame", xa, xa + L.PLAQUE_W - 6, -rise)
		lay.names[chosen][2] = -(rise - L.RIM) / 2
		return lay
	end }

C.LOOKS = looks
-- the preview's pages, each beside Now
C.PAGES = { { "Now", "F1", "F2", "G1", "G2" }, { "Now", "G3", "G4", "G5", "G6" } }
-- the look the window wears: the pick goes here
C.LOOK = "Now"
C.HEIGHT = looks[C.LOOK].height -- the strip

function C.Lay(W, H, open, hover, look)
	local lay = looks[look or C.LOOK].lay(W, H, open, hover)
	lay.caps = { { 0, 0, CAP, H }, { W - CAP, 0, CAP, H } }
	return lay
end
