-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one tab each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open one standing forward;
-- they stand on the chat's border, with room outside each end for the d-pad's
-- glyph. Pure: a look says where every texture and tab goes in a strip W by H
-- with one tab open and one under the mouse; ConvList.lua draws it.
--
-- Looks round 6 (docs/looks.md; ConvTrial.lua shows each as the window's real
-- top): every tab the window's own blue, its slate shaped as the main tabs'
-- plaques are, lit as the frame is (tools/make_convtab_art.py), no rim or trim;
-- the looks differ in shape, depth and how the open one comes forward:
-- hung plaques, tiles, tapered tabs, overlapping folders. The window wears C.LOOK.
local C = {}
WC.ConvLooks = C

C.IDLE_GLYPH = 0.6 -- a resting tab's chord, sunk
-- the strip's art over the chat well's top
C.OVER = 6

local CAP = 28 -- the d-pad glyph's room at each end
local NAME_X, CHORD_RIGHT = 10, 24 -- a name's left, a chord's centre from the right
local RUN = 64 -- a vine's art, its length in units

local AGENT = [[Interface\AddOns\WowCompanion_Agent\Art\]]

-- A piece: { stone, shade } or { tex, coord, wrapH, rgb } at x, y (units down
-- from the strip's top) w by h, in layer/sub; add, alpha; after: it starts
-- where the piece before it ends (ConvList.lua anchors it there).
local function stone(t, which, shade, x, y, w, h, layer, sub, add, alpha)
	t[#t + 1] = { stone = which, shade = shade, x = x, y = y, w = w, h = h,
		layer = layer or "BACKGROUND", sub = sub or 0, add = add, alpha = alpha }
end
-- a vine standing at x from y, h long, the rule's art turned a quarter
local function vVine(t, x, y, h, lit)
	local tex = lit and AGENT .. "ConvVine-Rule-Lit" or WC.Style.Vine("Mid")
	local n = h / RUN
	t[#t + 1] = { tex = tex, coord = { 0, 0, n, 0, 0, 1, n, 1 }, wrapH = true,
		x = x - 8, y = y, w = 16, h = h, layer = "BORDER", sub = lit and 2 or 1 }
end

-- tools/make_convtab_art.py's tabs, each drawn in three textures, ConvTab-<set>-
-- <Left|Run|Right>-<v> (and Shade<...> for the shadow it casts): a tab's body
-- (x, y, w, h) is its slab of slate, without the shadow it casts. Left reaches OUT outside the body's left side and IN inside
-- it, Right the same at the right, Run fills between; each piece runs from UP
-- over the body's top to DOWN under its foot, the body BH tall. Run is P units
-- of the slate, which repeats every P, so it is tiled a whole number of times
-- across the middle (stretched a little to fit): every piece meets the next
-- where the material is the same, so no join shows. All in units at the drawn
-- size; kx scales what is across (the ends, the period), ky what is down.
local V = 4
local SETS = {
	Hang = { OUT = 8, IN = 16, UP = 0, DOWN = 6, BH = 44, P = 96 },
	Plaque = { OUT = 8, IN = 16, UP = 2, DOWN = 0, BH = 30, P = 96 },
	Tile = { OUT = 8, IN = 16, UP = 2, DOWN = 6, BH = 20, P = 96 },
	Taper = { OUT = 8, IN = 16, UP = 2, DOWN = 0, BH = 30, P = 96 },
}
local function tex(set, piece) return ("%sConvTab-%s-%s-%d"):format(AGENT, set, piece, V) end

-- One tab of set at its body (x, y, w, h): o.kx (1), o.shade (draws its cast
-- shadow, at that alpha, under it), o.rgb, o.sub; o.glow (its art added over
-- it at that alpha, as light); o.cut hides that many units of its foot (the
-- art's bottom), as if behind what it stands in, o.cutTop as many of its top.
local function tab(t, set, x, y, w, h, o)
	local A = SETS[set]
	local kx, ky = o.kx or 1, h / A.BH
	local full = (A.UP + A.BH + A.DOWN) * ky
	local over = o.cutTop or 0
	local top, tall = y - A.UP * ky + over, full - (o.cut or 0) - over
	local u, v = over / full, (over + tall) / full
	local out, inn = A.OUT * kx, A.IN * kx
	local mid = w - 2 * inn
	-- a whole number of periods across the middle
	local n = math.max(1, math.floor(mid / (A.P * kx) + 0.5))
	local function three(prefix, rgb, alpha, sub, add)
		local p = {
			{ prefix .. "Left", x - out, out + inn, { 0, u, 0, v, 1, u, 1, v } },
			{ prefix .. "Run", x + inn, mid, { 0, u, 0, v, n, u, n, v }, true },
			{ prefix .. "Right", x + w - inn, inn + out, { 0, u, 0, v, 1, u, 1, v } },
		}
		for i, q in ipairs(p) do
			t[#t + 1] = { tex = tex(set, q[1]), coord = q[4], wrapH = q[5], rgb = rgb, alpha = alpha, add = add,
				x = q[2], y = top, w = q[3], h = tall, layer = "BACKGROUND", sub = sub, after = i > 1 }
		end
	end
	if o.shade then three("Shade", nil, o.shade, (o.sub or 1) - 1) end
	three("", o.rgb, nil, o.sub or 1)
	if o.glow then three("", nil, o.glow, (o.sub or 1) + 1, true) end
end

-- The tabs' places: one from x0 on for each conversation, gap apart; each
-- { key, i, x, w, on, hover, down (the mouse button held on it) }, all alike
-- across the strip
local function cells(W, open, hover, gap, down)
	local keys = WC.Conversations.list
	local w = (W - 2 * CAP - (#keys - 1) * gap) / #keys
	local out = {}
	for i, key in ipairs(keys) do
		local over = key == hover and key ~= open
		out[i] = { key = key, i = i, x = CAP + (i - 1) * (w + gap), w = w, on = key == open, hover = over,
			down = over and down }
	end
	return out
end
-- a tab's words: its name and chord in its cell, centred on y (from the strip's
-- top), alpha for a dimmed one
local function row(c, H, y, alpha)
	return { x = c.x, y = 0, w = c.w, h = H, name = NAME_X, chord = c.w - CHORD_RIGHT, dy = (y or H / 2) - H / 2,
		alpha = alpha }
end
-- a state's value: o[on], o[hover], o[down] or o[rest]
local function pick(c, o)
	return c.on and o.on or c.down and o.down or c.hover and o.hover or o.rest
end

-- Each look: { height, desc, lay = (W, H, open, hover, down) -> {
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

-- How a tab stands in each state: rgb, its tint (the slate in shade at rest,
-- a little lighter under the mouse, darker held down); glow, its own art
-- added over it as light (the open one lit, Blizzard's tabs light so under
-- the mouse); shade, the alpha of the shadow it casts
local STATE = {
	on = { rgb = { 1, 1, 1 }, glow = 0.35, shade = 0.85 },
	hover = { rgb = { 0.84, 0.84, 0.84 }, glow = 0.22, shade = 0.45 },
	down = { rgb = { 0.5, 0.5, 0.5 }, shade = 0.2 },
	rest = { rgb = { 0.68, 0.68, 0.68 }, shade = 0.45 },
}
local function state(c) return STATE[c.on and "on" or c.down and "down" or c.hover and "hover" or "rest"] end
-- a tab of set in c's state, its body at (x, y, w, h); o: tab()'s options
-- (o.sub and o.glow over the state's own)
local function stateTab(t, set, c, x, y, w, h, o)
	local s = state(c)
	o.rgb, o.glow, o.sub = s.rgb, o.glow or s.glow, o.sub or (c.on and 4 or 2)
	if o.shade then o.shade = s.shade end
	tab(t, set, x, y, w, h, o)
end
-- the slot a tab stands in, behind the chat's top edge: its foot in shadow
-- (Blizzard's own shadow overlay)
local function slot(t, c, H, sub)
	t[#t + 1] = { tex = [[Interface\Common\ShadowOverlay-Bottom]], x = c.x, y = H - 8, w = c.w, h = 8,
		layer = "BACKGROUND", sub = sub, alpha = 1 }
end

-- Hung: the plaque turned to hang, its top behind the title rule; the open
-- one hangs long, over the chat's top edge, lit and casting on it; the others
-- hang short in the rule's shade.
looks.K1 = { height = 30, desc = "Hung: slate plaques hanging from behind the title rule; the open one hangs long over the chat, lit and casting on it, the others short in shade.",
	lay = function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		local RULE = -7 -- the rule's foot
		for _, c in ipairs(cells(W, open, hover, 6, down)) do
			local foot = pick(c, { on = H + 6, hover = H - 8, down = H - 9.5, rest = H - 8 })
			-- the art is 44 tall to its foot, longer than any hangs: what is over the rule is cut off
			stateTab(pieces, "Hang", c, c.x, foot - 44, c.w, 44, { cutTop = RULE - (foot - 44), shade = true })
			rows[c.key] = row(c, H, (RULE + foot) / 2 + 1)
		end
		-- the rule's shadow over the tops
		pieces[#pieces + 1] = { tex = [[Interface\Common\ShadowOverlay-Top]], x = 0, y = RULE, w = W, h = 8,
			layer = "BACKGROUND", sub = 7, alpha = 0.8 }
		return { pieces = pieces, rows = rows }
	end }

-- Tiles: a slate tile each, its corners cut as the window's rim's are, lying
-- on the panel; the open one raised nearer (larger, lit, its shadow long on
-- the panel and the chat), the others flat in shade.
looks.K2 = { height = 30, desc = "Tiles: a slate tile each, its corners cut as the window's rim's are, on the panel; the open one raised nearer, larger and lit, casting on the chat.",
	lay = function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		for _, c in ipairs(cells(W, open, hover, 6, down)) do
			local k = pick(c, { on = 1.2, hover = 1, down = 0.96, rest = 1 })
			local h = 20 * k
			local grow = (k - 1) * 12
			local y = (H - h) / 2 + pick(c, { on = -0.5, hover = 0, down = 1, rest = 0 })
			stateTab(pieces, "Tile", c, c.x - grow, y, c.w + 2 * grow, h, { kx = k, shade = true })
			rows[c.key] = row(c, H, y + h / 2)
		end
		return { pieces = pieces, rows = rows }
	end }

-- Tapered: a slate tab each whose sides lean in toward its top, standing up
-- from behind the chat's top edge; the open one tall and lit, the others low
-- in shade.
looks.K3 = { height = 30, desc = "Tapered: slate tabs whose sides lean in toward the top, standing up from behind the chat's top edge; the open one tall and lit, the others low in shade.",
	lay = function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		for _, c in ipairs(cells(W, open, hover, 2, down)) do
			local y = pick(c, { on = 0, hover = 8, down = 9.5, rest = 8 })
			-- under the mouse it is lit more than the others' hover: its leaning
			-- shoulders hide the light a flat top would show
			stateTab(pieces, "Taper", c, c.x, y, c.w, 30, { cut = y, glow = c.hover and not c.down and 0.4 or nil })
			slot(pieces, c, H, c.on and 6 or 4)
			rows[c.key] = row(c, H, (y + H) / 2 + 0.5)
		end
		return { pieces = pieces, rows = rows }
	end }

-- Folders: the plaques overlapping as a file's dividers do, each behind the
-- one nearer the open tab, the open one in front of both its neighbours,
-- standing tallest and lit, its shadow on the next; the further a tab is
-- from the open one, the lower and darker it stands.
local OVERLAP = 10
looks.K4 = { height = 30, desc = "Folders: the slate plaques overlapping as a file's dividers, the open one in front, tallest and lit; each further tab behind the one nearer it, lower and darker.",
	lay = function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		local cs = cells(W, open, hover, -OVERLAP, down)
		local at
		for i, c in ipairs(cs) do if c.on then at = i end end
		at = at or 1
		for i, c in ipairs(cs) do
			local away = math.abs(i - at)
			local y = c.on and 0 or math.min(5 + 1.5 * away, 11) + (c.down and 1.5 or 0)
			local k = c.on and 1 or c.hover and 0.95 or c.down and 0.5 or math.max(0.76 - 0.09 * away, 0.4)
			-- nearer, higher in the draw order (sublevels -6 to 7: shadow, tab, light)
			tab(pieces, "Plaque", c.x, y, c.w, 30, { cut = y, rgb = { k, k, k }, shade = 1,
				glow = c.on and 0.35 or c.hover and not c.down and 0.4 or nil, sub = 5 - 2 * away })
			-- each tab's words on its uncovered part
			local r = row(c, H, (y + H) / 2 + 0.5)
			if i > at then r.name = r.name + OVERLAP end
			if i < at then r.chord = r.chord - OVERLAP end
			rows[c.key] = r
		end
		-- one slot across them all (one each, overlapping, drew a notch at each overlap)
		slot(pieces, { x = cs[1].x, w = cs[#cs].x + cs[#cs].w - cs[1].x }, H, 7)
		return { pieces = pieces, rows = rows }
	end }

C.LOOKS = looks
-- the preview's pages
C.PAGES = { { "Now", "K1", "K2" }, { "Now", "K3", "K4" } }
-- the look the window wears: the pick goes here
C.LOOK = "Now"
C.HEIGHT = looks[C.LOOK].height -- the strip

-- down: the hovered tab held
function C.Lay(W, H, open, hover, look, down)
	local lay = looks[look or C.LOOK].lay(W, H, open, hover, down)
	lay.caps = { { 0, 0, CAP, H }, { W - CAP, 0, CAP, H } }
	return lay
end
