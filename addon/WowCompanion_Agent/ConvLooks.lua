-- The conversations' tabs across the top of the Chat page (the player,
-- 2026-11-23): one cell each, a name in the normal font, its chord's glyphs or
-- its state ("12s", "new", the mic) beside it, a vine between cells, the open
-- cell lit; they stand on the chat's border, with room outside each end for
-- the d-pad's glyph. Pure: C.Lay says where every texture and cell goes in a
-- strip W by H; ConvList.lua draws it.
local C = {}
WC.ConvLooks = C

C.HEIGHT = 28 -- the strip
C.IDLE_GLYPH = 0.6 -- a resting tab's chord, sunk

local CAP = 28 -- the d-pad glyph's room at each end
local NAME_X, CHORD_RIGHT = 10, 24 -- a name's left, a chord's centre from the right
local LIT = 0.75 -- the open cell's stone, added over itself at this alpha
local SHADE_AT_REST = 0.8 -- a resting cell's stone
local RUN = 64 -- a vine's art, its length in units

local AGENT = [[Interface\AddOns\WowCompanion_Agent\Art\]]

-- A vine standing at x, the rule's art turned a quarter; tile: its repeats
local function divider(t, x, H, lit)
	t[#t + 1] = { tex = lit and AGENT .. "ConvVine-Rule-Lit" or WC.Style.Vine("Mid"),
		x = x - 8, y = 0, w = 16, h = H, tile = H / RUN, layer = "BORDER", sub = 1 }
end

-- pieces, every texture; rows, each cell's place and its words' (name: its
-- left, chord: the centre of its glyphs, and of its state; units in from the
-- cell's left); caps, the two glyphs' places { x, y, w, h }
function C.Lay(W, H, open)
	local keys = WC.Conversations.list
	local room = W - 2 * CAP
	local w = room / #keys
	local first, after = CAP, CAP + room
	local pieces, rows = {}, {}
	divider(pieces, first, H, keys[1] == open)
	divider(pieces, after, H, keys[#keys] == open)
	local caps = { { 0, 0, CAP, H }, { after, 0, CAP, H } }
	for i, key in ipairs(keys) do
		local x, on = first + (i - 1) * w, key == open
		pieces[#pieces + 1] = { stone = "claude", shade = on and 1 or SHADE_AT_REST,
			x = x, y = 0, w = w, h = H, layer = "BACKGROUND", sub = 0 }
		if on then
			pieces[#pieces + 1] = { stone = "claude", shade = 1, add = true, alpha = LIT,
				x = x, y = 0, w = w, h = H, layer = "BACKGROUND", sub = 1 }
		end
		if i > 1 then divider(pieces, x, H, on or keys[i - 1] == open) end
		rows[key] = { x = x, y = 0, w = w, h = H, name = NAME_X, chord = w - CHORD_RIGHT }
	end
	return { pieces = pieces, rows = rows, caps = caps }
end
