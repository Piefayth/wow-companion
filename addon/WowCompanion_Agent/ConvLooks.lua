-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one tab each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open one standing forward;
-- they stand on the chat's border, with room outside each end for the d-pad's
-- glyph. Pure: a look says where every texture and tab goes in a strip W by H
-- with one tab open and one under the mouse; ConvList.lua draws it.
--
-- Looks round 4 (docs/looks.md; ConvTrial.lua shows each as the window's real
-- top): every conversation tab the same tab (tools/make_convtab_art.py), the
-- open one joined to the border it stands on as the chosen main tab is joined
-- to the window's rim, the others that tab behind the border, H1..H6; and
-- round 3's G6 strip to compare. The window wears C.LOOK.
local C = {}
WC.ConvLooks = C

C.IDLE_GLYPH = 0.6 -- a resting tab's chord, sunk
-- the strip's art over the chat well's top (its border, its joins and their
-- shadow), for a look whose open tab joins the chat's border
C.OVER = 6

local CAP = 28 -- the d-pad glyph's room at each end
local NAME_X, CHORD_RIGHT = 10, 24 -- a name's left, a chord's centre from the right
local RUN = 64 -- a vine's art, its length in units

local AGENT = [[Interface\AddOns\WowCompanion_Agent\Art\]]
local SHADOW = [[Interface\Common\ShadowOverlay-]]

-- A piece: { stone, shade } or { color } or { fade, dir ("left", "right":
-- where it fades to) } or { tex, coord (4 or 8), wrapH, wrapV, tint }, at x, y
-- (units down from the strip's top) w by h, in layer/sub; add, alpha.
local function stone(t, which, shade, x, y, w, h, layer, sub, add, alpha)
	t[#t + 1] = { stone = which, shade = shade, x = x, y = y, w = w, h = h,
		layer = layer or "BACKGROUND", sub = sub or 0, add = add, alpha = alpha }
end
local function color(t, rgba, x, y, w, h, layer, sub)
	t[#t + 1] = { color = rgba, x = x, y = y, w = w, h = h, layer = layer or "BACKGROUND", sub = sub or 3 }
end
-- a vine standing at x from y, h long, the rule's art turned a quarter
local function vVine(t, x, y, h, lit)
	local tex = lit and AGENT .. "ConvVine-Rule-Lit" or WC.Style.Vine("Mid")
	local n = h / RUN
	t[#t + 1] = { tex = tex, coord = { 0, 0, n, 0, 0, 1, n, 1 }, wrapH = true,
		x = x - 8, y = y, w = 16, h = h, layer = "BORDER", sub = lit and 2 or 1 }
end
-- Blizzard's shadow overlay inside a cell's side ("Top")
local function shade(t, side, x, y, w, h, alpha)
	t[#t + 1] = { tex = SHADOW .. side, x = x, y = y, w = w, h = h, layer = "BACKGROUND", sub = 3, alpha = alpha }
end
-- a raised tab's cast on what lies beside it (WC.Style.Well's): a solid
-- line along its side at x, then a fade away from it (dir), h tall from y
local function cast(t, x, y, h, dir)
	local right = dir == "right"
	color(t, { 0, 0, 0, 0.5 }, right and x or x - 1, y, 1, h, "BORDER", 1)
	t[#t + 1] = { fade = { 0, 0, 0, 0.5 }, dir = dir, x = right and x + 1 or x - 13, y = y, w = 12, h = h,
		layer = "BORDER", sub = 1 }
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

-- The tabs (tools/make_convtab_art.py): ConvTab-<material>-<Join|Rest>, each
-- drawn in three columns (its left side, its middle stretched, its right
-- side), each side column reaching INNER inside the tab and SIDE outside it.
-- A join is the open tab and the border running up round it, RISE (the
-- strip's height) over the well's top line, joinH() tall from a unit over the
-- strip. A rest is the same tab alone, REST_H + 1 tall from a unit over its
-- top, its foot cut at the well's top line by its texture coordinates, so the
-- border passes in front of it at any height.
local ART = AGENT .. "ConvTab-%s-%s-1"
local RISE, REST_H, LIP_END = 28, 28, 16.3 -- LIP_END: the chat's top shadow's reach (make_frame_art.py's LIP)
local INNER = 8 -- the border's width, the tab's corner and a unit
local SIDE = { Join = 7, Rest = 1.5 }
local function joinH()
	return RISE + WC.Window.LAYOUT.INSET + LIP_END + 1
end
local function columns(t, set, xa, xb, y, h, layer, sub, v, tint)
	local side = SIDE[set:match("%-(%a+)$")]
	for _, p in ipairs({ { "Left", xa - side, side + INNER }, { "Run", xa + INNER, xb - xa - 2 * INNER },
		{ "Right", xb - INNER, INNER + side } }) do
		t[#t + 1] = { tex = ART:format(set, p[1]), coord = { 0, 1, 0, v or 1 }, tint = tint,
			x = p[2], y = y, w = p[3], h = h, layer = layer, sub = sub }
	end
end
-- the bronze rail along the well's top (ConvTab-Rail): each end from the
-- window's outer edge to REACH into the strip, meeting the window's rim in a
-- T; the run between; on the joins' rows
local REACH = 5
local function rail(t, W)
	local L = WC.Window.LAYOUT
	local out = L.RIM + L.GAP -- the window's outer edge, left of the strip
	for _, p in ipairs({ { "Left", -out, out + REACH }, { "Run", REACH, W - 2 * REACH }, { "Right", W - REACH, out + REACH } }) do
		t[#t + 1] = { tex = ART:format("Rail", p[1]), x = p[2], y = -1, w = p[3], h = joinH(), layer = "BORDER", sub = 0 }
	end
end

-- The tabs' places: one from x0 on for each conversation, gap apart (below 0
-- they overlap); each { key, i, x, w, on, hover }, all alike across the strip,
-- or, given each name's width (widths, by key), each as wide as its name and
-- chord need, from the left, all narrowed alike when they would not fit
local function cells(W, open, hover, gap, widths)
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
		out[i] = { key = key, i = i, x = x, w = ws[i] * k, on = key == open, hover = key == hover and key ~= open }
		x = x + ws[i] * k + gap
	end
	return out
end
-- a tab's words: its name and chord in its cell, dy down, alpha for a dimmed one
local function row(c, H, dy, alpha)
	return { x = c.x, y = 0, w = c.w, h = H, name = NAME_X, chord = c.w - CHORD_RIGHT, dy = dy or 0, alpha = alpha }
end

-- Each look: { height, desc, lay = (W, H, open, hover, widths) -> { pieces,
-- rows (by key), lip? (where the chat's top shadow starts: x, y) } }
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

-- Joined: the open tab and the chat well's border one piece, as the chosen
-- main tab and the window's rim are: the border runs up its sides and across
-- its top, its feet bend into the border, and its face is the well's floor,
-- with no edge between. The resting tabs stand behind the border, which
-- passes unbroken in front of them; hover lifts one toward it, unjoined. The
-- well's top shadow follows the outline: the join carries it, the look draws
-- it left of the join, and the window's own (Window.lua's lip) starts right
-- of it (lay.lip).
-- o: material (the art's: "Stone", the well's own border; "Bronze", the
-- window's rim on a rail), rest (a resting tab's top), lift (its hover), gap
-- (between tabs; below 0 they overlap, the nearer the open one the further
-- forward), dim { face, rim, words } (a resting tab's stone shade, its rim's
-- tint, its words' alpha), byName (each tab as wide as its name), cast (the
-- open tab's shadow on its neighbours), plaques (resting tabs the main tabs'
-- idle plaque instead of the open tab's own shape: round 3's G6)
local function joined(o)
	return function(W, H, open, hover, widths)
		local INSET = WC.Window.LAYOUT.INSET
		local pieces, rows, lip = {}, {}, nil
		if o.material == "Bronze" then rail(pieces, W) end
		local cs = cells(W, open, hover, o.gap, o.byName and widths)
		local at
		for _, c in ipairs(cs) do
			if c.on then at = c.i end
		end
		for _, c in ipairs(cs) do
			if c.on then
				local top = H - RISE
				stone(pieces, "you", 1, c.x, top, c.w, H + INSET - top, "ARTWORK", 0)
				columns(pieces, o.material .. "-Join", c.x, c.x + c.w, top - 1, joinH(), "ARTWORK", 1)
				shade(pieces, "Top", INSET, H + INSET, c.x - SIDE.Join - INSET, 24, 1)
				lip = { c.x + c.w + SIDE.Join, H + INSET }
				if o.cast and cs[c.i + 1] then cast(pieces, c.x + c.w, top + 4, H - top - 4, "right") end
				if o.cast and cs[c.i - 1] then cast(pieces, c.x, top + 4, H - top - 4, "left") end
				rows[c.key] = row(c, H, top / 2)
			else
				local top = o.rest - (c.hover and o.lift or 0)
				if o.plaques then
					plaque(pieces, c.x, c.w, top, H)
					if c.hover then plaque(pieces, c.x, c.w, top, H, true, 0.4) end
					rows[c.key] = row(c, H, top / 2)
				else
					local lit = c.hover and 1.2 or 1
					local r = #cs - math.abs(c.i - (at or c.i)) -- its place from the back
					stone(pieces, "you", o.dim.face * lit, c.x, top, c.w, H - top, "BACKGROUND", 2 * r - 8)
					columns(pieces, o.material .. "-Rest", c.x, c.x + c.w, top - 1, H - top + 1, "BACKGROUND",
						2 * r - 7, (H - top + 1) / (REST_H + 1), math.min(1, o.dim.rim * lit))
					-- overlapping, its words clear of the neighbour in front of it
					local words = row(c, H, top / 2, not c.hover and o.dim.words or nil)
					local under = math.max(0, -o.gap)
					if at and c.i > at then words.name = words.name + under end
					if at and c.i < at then words.chord = words.chord - under end
					rows[c.key] = words
				end
			end
		end
		return { pieces = pieces, rows = rows, lip = lip }
	end
end

looks.G6 = { height = 28, desc = "Round 3's G6: the chat well's rim runs up round the open tab, fillet feet, its face the chat's floor; resting tabs the main tabs' plaque, feet behind the rim.",
	lay = joined({ material = "Stone", rest = 7, lift = 2, gap = 4, plaques = true }) }
looks.H1 = { height = 28, desc = "Stone: the well's own grey rim round every tab; the open one joined, the others set back 6 behind the rim, face and rim dimmed.",
	lay = joined({ material = "Stone", rest = 6, lift = 3, gap = 4, dim = { face = 0.7, rim = 0.7 } }) }
looks.H2 = { height = 28, desc = "Stone folders: H1's tabs overlapping as a folder's, the nearer the open one the further forward; the open tab's shadow on its neighbours.",
	lay = joined({ material = "Stone", rest = 5, lift = 3, gap = -10, dim = { face = 0.7, rim = 0.65 }, cast = true }) }
looks.H3 = { height = 28, desc = "Bronze: the window's rim at two thirds its width round every tab, on a bronze rail across the window as the title rule; the others set back 6, rims darkened as the main tabs' idle trim.",
	lay = joined({ material = "Bronze", rest = 6, lift = 3, gap = 4, dim = { face = 0.7, rim = 0.6 } }) }
looks.H4 = { height = 28, desc = "Bronze by name: H3, each tab as wide as its name and chord, from the left; the open tab's shadow on its neighbours.",
	lay = joined({ material = "Bronze", rest = 6, lift = 3, gap = 4, dim = { face = 0.7, rim = 0.6 }, byName = true, cast = true }) }
looks.H5 = { height = 28, desc = "Bronze deep: the resting tabs sunk 12 behind the rail, only their heads showing, face, rim and words dimmed; the open tab's shadow on them.",
	lay = joined({ material = "Bronze", rest = 12, lift = 4, gap = 4, dim = { face = 0.55, rim = 0.5, words = 0.75 }, cast = true }) }
looks.H6 = { height = 28, desc = "Bronze folders: H3's tabs overlapping as a folder's, the nearer the open one the further forward; the open tab's shadow on its neighbours.",
	lay = joined({ material = "Bronze", rest = 5, lift = 3, gap = -10, dim = { face = 0.7, rim = 0.6 }, cast = true }) }

C.LOOKS = looks
-- the preview's pages, each beside G6
C.PAGES = { { "G6", "H1", "H2", "H3" }, { "G6", "H4", "H5", "H6" } }
-- the look the window wears: the pick goes here
C.LOOK = "Now"
C.HEIGHT = looks[C.LOOK].height -- the strip

-- widths: each name's width, by key (for a look whose tabs fit their names)
function C.Lay(W, H, open, hover, widths, look)
	local lay = looks[look or C.LOOK].lay(W, H, open, hover, widths)
	lay.caps = { { 0, 0, CAP, H }, { W - CAP, 0, CAP, H } }
	-- the chat's top shadow, from the well's inside unless a join moved it
	lay.lip = lay.lip or { WC.Window.LAYOUT.INSET, H + WC.Window.LAYOUT.INSET }
	return lay
end
