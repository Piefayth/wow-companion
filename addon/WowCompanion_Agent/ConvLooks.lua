-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one tab each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open one standing forward;
-- they stand on the chat's border, with room outside each end for the d-pad's
-- glyph. Pure: a look says where every texture and tab goes in a strip W by H
-- with one tab open and one under the mouse; ConvList.lua draws it.
--
-- Looks round 7 (docs/looks.md; ConvTrial.lua shows each as the window's real
-- top): every tab the window's own blue, its slate shaped as the main tabs'
-- plaques are, lit as the frame is (tools/make_convtab_art.py), no rim or trim;
-- round 6's tapered tabs and folders, and how they meet the chat's border:
-- apart or overlapping, the open one behind the border or joined through it
-- into the chat. The window wears C.LOOK.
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
local V = 5
local SETS = {
	Plaque = { OUT = 8, IN = 16, UP = 2, DOWN = 0, BH = 36, P = 96 },
	Taper = { OUT = 8, IN = 16, UP = 2, DOWN = 0, BH = 36, P = 96 },
	PlaqueJoin = { OUT = 8, IN = 16, UP = 2, DOWN = 0, BH = 34, P = 96 },
	TaperJoin = { OUT = 8, IN = 16, UP = 2, DOWN = 0, BH = 34, P = 96 },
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

-- The tabs stand in the chat well's border as the main tabs stand in the
-- window's rim. A resting tab's foot is behind the border: the border passes
-- in front of it, its top edge unbroken, and the slot it stands in is in
-- shadow. The open tab, joined (<set>Join), comes down over the border to the
-- chat's floor: the border passes behind it, bending up into its sides by a
-- fillet, and its face fades at its foot into the floor's own tone under its
-- top shadow, so it runs on into the chat with no line where it meets it;
-- lit in its art (a glow added over it would end in a line at its foot).
local INSET = 4 -- the wells' border (Window.lua's)
local ART_H = 36 -- the tabs' art, to its foot
-- a shadow overlay of Blizzard's: the slot behind the border
local function shadow(t, x, w, y, h, sub)
	t[#t + 1] = { tex = [[Interface\Common\ShadowOverlay-Bottom]], x = x, y = y, w = w, h = h,
		layer = "BACKGROUND", sub = sub }
end

-- A strip of set's tabs. o.overlap: the tabs overlap that much as a file's
-- dividers do, each behind the one nearer the open tab (the further, the
-- lower and darker); else they stand apart. o.join: the open tab comes down
-- over the border into the chat; else its foot is behind the border too.
local function strip(set, o)
	return function(W, H, open, hover, down)
		local pieces, rows = {}, {}
		local over = o.overlap or 0
		local cs = cells(W, open, hover, over > 0 and -over or 2, down)
		local at = 1
		for i, c in ipairs(cs) do if c.on then at = i end end
		for i, c in ipairs(cs) do
			local away = math.abs(i - at)
			local y = c.on and 0 or (over > 0 and math.min(5 + 1.5 * away, 11) or 8) + (c.down and 1.5 or 0)
			local k = c.on and 1 or c.hover and 0.95 or c.down and 0.5
				or (over > 0 and math.max(0.76 - 0.09 * away, 0.4) or 0.68)
			-- nearer, higher in the draw order (sublevels -6 to 7: shadow, tab, light)
			local sub = over > 0 and 5 - 2 * away or c.on and 5 or 2
			if c.on and o.join then
				tab(pieces, set .. "Join", c.x, 0, c.w, H + INSET, { shade = 1, sub = sub })
			else
				tab(pieces, set, c.x, y, c.w, ART_H, { cut = y + ART_H - H, rgb = { k, k, k },
					shade = over > 0 and 1 or nil, sub = sub,
					glow = c.on and 0.35 or c.hover and not c.down and 0.4 or nil })
			end
			if over == 0 and not (c.on and o.join) then
				shadow(pieces, c.x, c.w, H - 8, 8, sub + 2)
			end
			-- each tab's words on its uncovered part
			local r = row(c, H, (y + H) / 2 + 0.5)
			if i > at and over > 0 then r.name = r.name + over end
			if i < at and over > 0 then r.chord = r.chord - over end
			rows[c.key] = r
		end
		-- overlapping, one slot across them all (one each drew a notch at each
		-- overlap), over every tab but a joined open one
		if over > 0 then
			shadow(pieces, cs[1].x, cs[#cs].x + cs[#cs].w - cs[1].x, H - 8, 8, o.join and 4 or 7)
		end
		return { pieces = pieces, rows = rows }
	end
end

looks.K3 = { height = 30, desc = "Round 6's K3: tapered slate tabs apart, every foot behind the chat's border; the open one tall and lit.",
	lay = strip("Taper", {}) }
looks.K4 = { height = 30, desc = "Round 6's K4: round slate plaques overlapping as a file's dividers, every foot behind the border; the open one in front, tall and lit.",
	lay = strip("Plaque", { overlap = 10 }) }
looks.M1 = { height = 30, desc = "K3 joined: tapered tabs apart; the open one comes down over the border into the chat, the border behind it, its face running into the chat's shadow.",
	lay = strip("Taper", { join = true }) }
looks.M2 = { height = 30, desc = "K3 overlapping: tapered tabs overlapping as a file's dividers, every foot behind the border; the open one in front.",
	lay = strip("Taper", { overlap = 10 }) }
looks.M3 = { height = 30, desc = "M2 joined: tapered tabs overlapping; the open one in front comes down over the border into the chat, the border behind it.",
	lay = strip("Taper", { overlap = 10, join = true }) }
looks.M4 = { height = 30, desc = "K4 joined: round plaques overlapping; the open one in front comes down over the border into the chat, the border behind it.",
	lay = strip("Plaque", { overlap = 10, join = true }) }

C.LOOKS = looks
-- the preview's pages
C.PAGES = { { "K3", "M1", "M2", "M3" }, { "K4", "M4" } }
-- the look the window wears: the pick goes here
C.LOOK = "Now"
C.HEIGHT = looks[C.LOOK].height -- the strip

-- down: the hovered tab held
function C.Lay(W, H, open, hover, look, down)
	local lay = looks[look or C.LOOK].lay(W, H, open, hover, down)
	lay.caps = { { 0, 0, CAP, H }, { W - CAP, 0, CAP, H } }
	return lay
end
