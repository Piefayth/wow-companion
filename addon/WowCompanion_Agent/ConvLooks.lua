-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one tab each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open one standing forward;
-- they stand on the chat's border, with room outside each end for the d-pad's
-- glyph. Pure: a look says where every texture and tab goes in a strip W by H
-- with one tab open and one under the mouse; ConvList.lua draws it.
--
-- Looks round 6 (docs/looks.md; ConvTrial.lua shows each as the window's real
-- top): each tab a thing of its own material, painted (tools/make_convtab_art.py),
-- the same thing for every tab, the open one forward: cloth banners, hung
-- signboards, leather index tabs, tacked notices. The window wears C.LOOK.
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
-- (x, y, w, h) is its cloth, board, leather or paper, without what hangs or
-- falls outside it (a pole, chains, a shadow). Left reaches OUT outside the body's left side and IN inside
-- it, Right the same at the right, Run fills between; each piece runs from UP
-- over the body's top to DOWN under its foot, the body BH tall. Run is P units
-- of the material, which repeats every P, so it is tiled a whole number of times
-- across the middle (stretched a little to fit): every piece meets the next
-- where the material is the same, so no join shows. All in units at the drawn
-- size; kx scales what is across (the ends, the period), ky what is down.
local V = 3
local SETS = {
	Banner = { OUT = 16, IN = 16, UP = 2, DOWN = 6, BH = 30, P = 64 },
	Sign = { OUT = 6, IN = 10, UP = 9, DOWN = 5, BH = 20, P = 64 },
	Leather = { OUT = 6, IN = 10, UP = 2, DOWN = 0, BH = 30, P = 64 },
	Note = { OUT = 6, IN = 10, UP = 2, DOWN = 5, BH = 20, P = 64 },
}
local function tex(set, piece) return ("%sConvTab-%s-%s-%d"):format(AGENT, set, piece, V) end

-- One tab of set at its body (x, y, w, h): o.kx (1), o.shade (draws its cast
-- shadow, at that alpha, under it), o.rgb, o.sub; o.glow (its art added over
-- it at that alpha, as light); o.cut hides that many units of its foot (the
-- art's bottom), as if behind what it stands in.
local function tab(t, set, x, y, w, h, o)
	local A = SETS[set]
	local kx, ky = o.kx or 1, h / A.BH
	local top, full = y - A.UP * ky, (A.UP + A.BH + A.DOWN) * ky
	local tall = full - (o.cut or 0)
	local v = tall / full
	local out, inn = A.OUT * kx, A.IN * kx
	local mid = w - 2 * inn
	-- a whole number of periods across the middle
	local n = math.max(1, math.floor(mid / (A.P * kx) + 0.5))
	local function three(prefix, rgb, alpha, sub, add)
		local p = {
			{ prefix .. "Left", x - out, out + inn, { 0, 0, 0, v, 1, 0, 1, v } },
			{ prefix .. "Run", x + inn, mid, { 0, 0, 0, v, n, 0, n, v }, true },
			{ prefix .. "Right", x + w - inn, inn + out, { 0, 0, 0, v, 1, 0, 1, v } },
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

-- How a tab stands in each state: rgb, its tint (in shade at rest, nearly lit
-- under the mouse, darker held down); glow, its own art added over it as
-- light (Blizzard's tabs light so under the mouse); shade, the alpha of the
-- shadow it casts; and each look's own place for it
local STATE = {
	on = { rgb = { 1, 1, 1 }, shade = 0.8 },
	hover = { rgb = { 0.7, 0.7, 0.72 }, glow = 0.3, shade = 0.4 },
	down = { rgb = { 0.4, 0.4, 0.42 }, shade = 0.15 },
	rest = { rgb = { 0.52, 0.52, 0.55 }, shade = 0.4 },
}
local function state(c) return STATE[c.on and "on" or c.down and "down" or c.hover and "hover" or "rest"] end
-- a tab of set in c's state, its body at (x, y, w, h); o: tab()'s options
local function stateTab(t, set, c, x, y, w, h, o)
	local s = state(c)
	o.rgb, o.glow, o.sub = s.rgb, s.glow, c.on and 4 or 2
	if o.shade then o.shade = s.shade end
	tab(t, set, x, y, w, h, o)
end
-- a name's alpha: full, but held down
local function words(c) return c.down and 0.75 or nil end

-- Banners: dyed cloth hung from the title rule on an iron rod, folds and a
-- dagged hem. The open one hangs long, lit; the others hang short in the
-- rule's shade; under the mouse one drops toward it, and held it is drawn
-- back up.
looks.K1 = { height = 34, desc = "Banners: wine-dyed cloth hung on turned iron poles under the title rule, folds and a weighted hem; the open one hangs long, lit, the others short in shade.",
	lay = function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		local TOP = -5 -- the cloth's top, its rod under the rule's foot
		for _, c in ipairs(cells(W, open, hover, 8, down)) do
			local h = pick(c, { on = 38, hover = 28, down = 26.5, rest = 28 })
			stateTab(pieces, "Banner", c, c.x, TOP, c.w, h, { shade = true })
			rows[c.key] = row(c, H, TOP + 4 + (h - 8) * 0.45, words(c))
		end
		return { pieces = pieces, rows = rows }
	end }

-- Signs: a signboard each, hung on two chains from the title rule; the open one
-- nearer (larger, lower, lit, its shadow on the panel), the others back in
-- shade; under the mouse one swings nearer, held it is pushed back.
looks.K2 = { height = 32, desc = "Signs: a weathered signboard each, iron-strapped, hung on forged chains from the title rule; the open one nearer, larger and lit, the others back in shade.",
	lay = function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		local RULE, UP = -7, 9 -- the rule's foot; the chains' length at full size
		for _, c in ipairs(cells(W, open, hover, 6, down)) do
			local k = pick(c, { on = 1.15, hover = 0.97, down = 0.94, rest = 0.97 })
			local grow = (k - 1) * 10
			local y, h = RULE + UP * k, 20 * k
			stateTab(pieces, "Sign", c, c.x - grow, y, c.w + 2 * grow, h, { kx = k, shade = true })
			rows[c.key] = row(c, H, y + h / 2, words(c))
		end
		return { pieces = pieces, rows = rows }
	end }

-- Leather: index tabs of tooled leather standing up from behind the chat's
-- top edge, as a book's tabs from its pages; the open one stands tall and
-- lit, the others low in shade; under the mouse one rises, held it sinks.
looks.K3 = { height = 28, desc = "Leather: a file's tapered leather index tabs standing up from behind the chat's top edge, their tops curled over; the open one tall and lit, the others low in shade.",
	lay = function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		for _, c in ipairs(cells(W, open, hover, 4, down)) do
			local y = pick(c, { on = 0, hover = 7, down = 8.5, rest = 7 })
			stateTab(pieces, "Leather", c, c.x, y, c.w, 30, { cut = y })
			-- the slot it stands in: its foot in shadow (Blizzard's own shadow overlay)
			pieces[#pieces + 1] = { tex = [[Interface\Common\ShadowOverlay-Bottom]], x = c.x, y = H - 8, w = c.w, h = 8,
				layer = "BACKGROUND", sub = c.on and 6 or 4, alpha = 1 }
			rows[c.key] = row(c, H, (y + H) / 2 + 0.5, words(c))
		end
		return { pieces = pieces, rows = rows }
	end }

-- Notices: a parchment notice each, tacked to the panel as on a town's
-- notice board, written in ink; the open one pinned nearer (larger, lit, its
-- shadow on the panel), the others older and dimmer behind; under the mouse
-- one comes nearer, held it is pressed flat.
local INK = { 0.11, 0.06, 0.03 }
looks.K4 = { height = 28, desc = "Notices: a parchment notice each, tacked to the panel as on a town's notice board, in ink; the open one nearer, larger and lit, the others dimmer behind.",
	lay = function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		for _, c in ipairs(cells(W, open, hover, 6, down)) do
			local k = pick(c, { on = 1.18, hover = 0.97, down = 0.95, rest = 0.97 })
			local h = 20 * k
			local grow = (k - 1) * 10
			local y = (H - h) / 2 + pick(c, { on = 0, hover = 0.5, down = 1.5, rest = 0.5 })
			local s = pick(c, { on = { 1, 1, 1 }, hover = { 0.7, 0.68, 0.64 }, down = { 0.52, 0.5, 0.46 }, rest = { 0.6, 0.58, 0.54 } })
			tab(pieces, "Note", c.x - grow, y, c.w + 2 * grow, h, { kx = k, rgb = s, sub = c.on and 4 or 2,
				shade = pick(c, { on = 0.9, hover = 0.3, down = 0.15, rest = 0.3 }), glow = c.on and 0.18 or c.hover and not c.down and 0.06 or nil })
			local r = row(c, H, y + h / 2 + 0.5)
			r.ink = INK
			rows[c.key] = r
		end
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
