-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one tab each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, the open one standing forward;
-- they stand behind the chat's border, with room outside each end for the
-- d-pad's glyph. Pure: C.Lay says where every texture and tab goes in a strip
-- W by H with one tab open and one under the mouse; ConvList.lua draws it.
--
-- The look (the player's pick of round 7's M2, 2026-12-02; docs/looks.md):
-- tapered tabs of the window's own blue slate (tools/make_convtab_art.py),
-- overlapping as a file's dividers, each in front of the one to its right, so
-- nothing but the open tab changes as the open one moves (the player,
-- 2026-12-02: a wrap from one end to the other moved every tab), every resting
-- tab alike (the player, 2026-12-02: tabs changing size with
-- distance were hideous); the open one in front, tall and lit. Their
-- feet stand behind the chat well's border, as the main tabs' stand behind the
-- window's rim: the border passes in front, its top edge unbroken, and the
-- slot behind it is in shadow.
local C = {}
WC.ConvLooks = C

C.IDLE_GLYPH = 0.6 -- a resting tab's chord, sunk
-- the strip's art over the chat well's top
C.OVER = 6
C.HEIGHT = WC.Style.HEAD_H -- the strip: the window's header band

local CAP = 28 -- the d-pad glyph's room at each end
local NAME_X, CHORD_RIGHT = 10, 24 -- a name's left, a chord's centre from the right
local OVERLAP = 10 -- each tab over the next

-- tools/make_convtab_art.py's tab, drawn in three textures, ConvTab-<Taper|TaperOpen>-
-- <Left|Run|Right>-<v> (and Shade<...> for the shadow it casts): a tab's body
-- (x, y, w, h) is its slab of slate, without the shadow it casts. Left reaches
-- OUT outside the body's left side and IN inside it, Right the same at the
-- right, Run fills between; each piece runs from UP over the body's top to its
-- foot, ART_H down. Run is P units of the slate, which repeats every P, so it
-- is tiled a whole number of times across the middle (stretched a little to
-- fit): every piece meets the next where the slate is the same, so no join
-- shows. All in units.
local ART = [[Interface\AddOns\WowCompanion_Agent\Art\ConvTab-%s-%s-7]]
local OUT, IN, UP, ART_H, P = 8, 16, 2, 36, 96

-- One tab at its body (x, y, w): o.shade (its cast shadow's alpha, under it),
-- o.rgb, o.sub; o.open (the open tab's art, its slate bluer: TaperOpen); o.glow
-- (its art added over it at that alpha, as light); its
-- foot at foot (from the strip's top), the art's bottom below it hidden, as
-- if behind the border it stands in. Each piece of a three is anchored to
-- the one before it (ConvList.lua: placed apart, a pixel column fell between).
local function tab(t, x, y, w, foot, o)
	local top, full = y - UP, UP + ART_H
	local tall = foot - top
	local v = tall / full
	local mid = w - 2 * IN
	-- a whole number of periods across the middle
	local n = math.max(1, math.floor(mid / P + 0.5))
	local function three(set, prefix, rgb, alpha, sub, add)
		local p = {
			{ prefix .. "Left", x - OUT, OUT + IN, { 0, 0, 0, v, 1, 0, 1, v } },
			{ prefix .. "Run", x + IN, mid, { 0, 0, 0, v, n, 0, n, v }, true },
			{ prefix .. "Right", x + w - IN, IN + OUT, { 0, 0, 0, v, 1, 0, 1, v } },
		}
		for i, q in ipairs(p) do
			t[#t + 1] = { tex = ART:format(set, q[1]), coord = q[4], wrapH = q[5], rgb = rgb, alpha = alpha, add = add,
				x = q[2], y = top, w = q[3], h = tall, layer = "BACKGROUND", sub = sub, after = i > 1 }
		end
	end
	local set = o.open and "TaperOpen" or "Taper"
	three("Taper", "Shade", nil, o.shade, o.sub - 1)
	three(set, "", o.rgb, nil, o.sub)
	if o.glow then three(set, "", nil, o.glow, o.sub + 1, true) end
end

-- the tabs' places: one for each conversation, each overlapping the next;
-- each { key, x, w, on, hover, down (the mouse button held on it) }
local function cells(W, open, hover, down)
	local keys = WC.Conversations.list
	local w = (W - 2 * CAP + (#keys - 1) * OVERLAP) / #keys
	local out = {}
	for i, key in ipairs(keys) do
		local over = key == hover and key ~= open
		out[i] = { key = key, x = CAP + (i - 1) * (w - OVERLAP), w = w, on = key == open, hover = over,
			down = over and down }
	end
	return out
end

-- A piece: { tex, coord, wrapH, rgb } at x, y (units down from the strip's
-- top) w by h, in layer/sub; add, alpha; after: it starts where the piece
-- before it ends (ConvList.lua anchors it there). A row: a tab's words, its
-- name and chord in its cell centred at h / 2 + dy. Returns { pieces, rows (by
-- key), caps (the d-pad glyphs' rects) }; down: the hovered tab held.
function C.Lay(W, H, open, hover, down)
	local pieces, rows = {}, {}
	local cs = cells(W, open, hover, down)
	for i, c in ipairs(cs) do
		local y = c.on and 0 or 5 + (c.down and 2.5 or 0)
		-- at the slate's own saturation, light alone tells the states apart: the open
		-- one lit most, under the mouse between it and the rest, held darker and sunk
		local k = c.on and 1 or c.hover and 0.9 or c.down and 0.55 or 0.76
		-- the open one in front, then left over right (sublevels -8 to 6: shadow, tab, light)
		tab(pieces, c.x, y, c.w, H, { rgb = { k, k, k }, shade = 1, sub = c.on and 5 or 3 - 2 * (i - 1), open = c.on,
			glow = c.on and 0.6 or c.hover and not c.down and 0.2 or nil })
		-- each tab's words clear of both overlaps, wherever the open one is
		local r = { x = c.x, y = 0, w = c.w, h = H, dy = (y + 1) / 2,
			name = NAME_X + (i > 1 and OVERLAP or 0), chord = c.w - CHORD_RIGHT - (i < #cs and OVERLAP or 0) }
		rows[c.key] = r
	end
	-- the slot behind the border, in shadow (Blizzard's own shadow overlay),
	-- one across them all (one each drew a notch at each overlap)
	pieces[#pieces + 1] = { tex = [[Interface\Common\ShadowOverlay-Bottom]], x = cs[1].x, y = H - 8,
		w = cs[#cs].x + cs[#cs].w - cs[1].x, h = 8, layer = "BACKGROUND", sub = 7 }
	return { pieces = pieces, rows = rows, caps = { { 0, 0, CAP, H }, { W - CAP, 0, CAP, H } } }
end
