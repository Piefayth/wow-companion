-- The keyboard's look, WoW Companion's (its Style.lua): the Companion window's two
-- slates and rim, its drawer's rule between rows, its stone buttons, bronze words, lit
-- while the highlight is on them, and the pad's buttons drawn as Blizzard's prompt
-- icons. Art/ holds copies of WoW Companion's textures (tools/art/make_button_art.py
-- draws the buttons into WowCompanion/Art), so it needs nothing of WoW Companion.
local _, KB = ...

local ART = [[Interface\AddOns\SimpleController_Keyboard\Art\]]
local BRONZE, BRONZE_LIT, DIM = { 0.78, 0.66, 0.45 }, { 0.95, 0.80, 0.53 }, { 0.5, 0.5, 0.5 }
-- a word the keyboard offers (HEAD, the window's headings' pale bronze) and what
-- tells how (BRONZE)
KB.HEAD, KB.BRONZE = { 0.93, 0.85, 0.68 }, BRONZE

-- A panel as the Companion window is: its slate, darkened, in its bronze rim. The rim
-- is the window's foot and sides (Frame-*-22, copies of WowCompanion_Agent/Art) all
-- round, the foot turned over for the top: a panel has no title band.
local RIM = 6
local FRAME = ART .. "Frame-%s-22"
function KB.Dialog(frame)
	local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
	KB.Stone(bg, "dark", 0.72)
	bg:SetPoint("TOPLEFT", RIM, -RIM)
	bg:SetPoint("BOTTOMRIGHT", -RIM, RIM)
	local function piece(name, flip)
		local t = frame:CreateTexture(nil, "BORDER")
		t:SetTexture(FRAME:format(name))
		if flip then t:SetTexCoord(0, 1, 1, 0) end
		return t
	end
	local corners = {
		TOPLEFT = piece("BottomLeftCorner", true), TOPRIGHT = piece("BottomRightCorner", true),
		BOTTOMLEFT = piece("BottomLeftCorner"), BOTTOMRIGHT = piece("BottomRightCorner"),
	}
	for point, t in pairs(corners) do
		t:SetSize(RIM, RIM)
		t:SetPoint(point)
	end
	local top, bottom = piece("BottomEdge", true), piece("BottomEdge")
	top:SetPoint("TOPLEFT", corners.TOPLEFT, "TOPRIGHT")
	top:SetPoint("BOTTOMRIGHT", corners.TOPRIGHT, "BOTTOMLEFT")
	bottom:SetPoint("TOPLEFT", corners.BOTTOMLEFT, "TOPRIGHT")
	bottom:SetPoint("BOTTOMRIGHT", corners.BOTTOMRIGHT, "BOTTOMLEFT")
	local left, right = piece("LeftEdge"), piece("RightEdge")
	left:SetPoint("TOPLEFT", corners.TOPLEFT, "BOTTOMLEFT")
	left:SetPoint("BOTTOMRIGHT", corners.BOTTOMLEFT, "TOPRIGHT")
	right:SetPoint("TOPLEFT", corners.TOPRIGHT, "BOTTOMLEFT")
	right:SetPoint("BOTTOMRIGHT", corners.BOTTOMRIGHT, "TOPRIGHT")
end

-- never snapped to the pixel grid: the game snaps each texture's edges on its own, and
-- a line's pieces then land a pixel apart (as WoW Companion's Unsnapped)
local function unsnapped(t)
	t:SetTexelSnappingBias(0)
	t:SetSnapToPixelGrid(false)
	return t
end
-- The rule between a panel's rows, as the Companion window's drawer has over its legend
-- (Drawer-*-25, copies of WowCompanion_Agent/Art): the title rule's bronze, rim to rim,
-- each end forged into the rim (the right end's art; the rim is a mirror image, so the
-- left's is it turned over). `owner` spans the panel's whole width, RULE tall.
KB.RULE = 3
function KB.Rule(owner)
	local function piece(name)
		local t = unsnapped(owner:CreateTexture(nil, "OVERLAY"))
		t:SetTexture(ART .. "Drawer-" .. name .. "-25", "CLAMP", "CLAMP")
		return t
	end
	local left, right, run = piece("RightRule"), piece("RightRule"), piece("Rule")
	left:SetTexCoord(1, 0, 0, 1)
	left:SetPoint("TOPLEFT")
	left:SetPoint("BOTTOMRIGHT", owner, "BOTTOMLEFT", RIM, 0)
	right:SetPoint("TOPRIGHT")
	right:SetPoint("BOTTOMLEFT", owner, "BOTTOMRIGHT", -RIM, 0)
	run:SetPoint("TOPLEFT", left, "TOPRIGHT")
	run:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
end

-- A stone tiled over texture t: "dark", the panel's (Slate-6), or "light", the
-- Companion chat's replies' (SlateLight-6), under what is read; `shade` darkens it
local STONE = { dark = ART .. "Slate-6", light = ART .. "SlateLight-6" }
function KB.Stone(t, which, shade)
	t:SetTexture(STONE[which], "REPEAT", "REPEAT")
	t:SetHorizTile(true)
	t:SetVertTile(true)
	if shade then t:SetVertexColor(shade, shade, shade) end
end

-- A pad button's picture for the active controller (Blizzard's prompt icons), a
-- texture of parent's `size` tall, else its name in text. The newer icons sit on a
-- 76 x 75 canvas with padding round it, so they are drawn larger by that much (as
-- Blizzard's InputIconTextureMixin does); the stick presses (L3, R3) are cut to the
-- stick and its label, their press arrow left off (as WoW Companion's glyphs).
local PADDED_W, PADDED_H, PADDED_SCALE = 76, 75, 76 / 66
local PRESS_CROP = { 10, 66, 27, 64 } -- x0, x1, y0, y1 in the canvas's pixels
function KB.Glyph(parent, key, size)
	local ok, atlas = pcall(InputIconTextureSetUtility.GetNormalActiveInputIconButtonTexture, key)
	local info = ok and type(atlas) == "string" and C_Texture.GetAtlasInfo(atlas)
	if not info then
		local t = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		t:SetText(GetBindingText(key))
		return t
	end
	local t = parent:CreateTexture(nil, "OVERLAY")
	local padded = info.width == PADDED_W and info.height == PADDED_H
	if padded and (key == "PADLSTICK" or key == "PADRSTICK") and info.file then
		local w = info.width / (info.rightTexCoord - info.leftTexCoord)
		local h = info.height / (info.bottomTexCoord - info.topTexCoord)
		local left, top, c = info.leftTexCoord * w, info.topTexCoord * h, PRESS_CROP
		t:SetTexture(info.file)
		t:SetTexCoord((left + c[1]) / w, (left + c[2]) / w, (top + c[3]) / h, (top + c[4]) / h)
		t:SetSize(size * (c[2] - c[1]) / (c[4] - c[3]), size)
	else
		t:SetAtlas(atlas)
		local s = padded and size * PADDED_SCALE or size
		t:SetSize(s, s)
	end
	return t
end

-- the buttons' words in bronze, dim while off: GameFontHighlight's face, at `size`
-- (its own when nil)
local fonts = {}
local function fontsOf(size)
	local made = fonts[size or 0]
	if made then return made end
	local function font(colour, off)
		local f = CreateFont(("SimpleControllerKeyboardFont%s%s"):format(size or "", off and "Off" or ""))
		f:CopyFontObject(GameFontHighlight)
		if size then
			local file, _, flags = f:GetFont()
			f:SetFont(file, size, flags or "")
		end
		f:SetTextColor(unpack(colour))
		return f
	end
	made = { font(BRONZE), font(DIM, true) }
	fonts[size or 0] = made
	return made
end

-- A slab of dark stone with cut corners in a bark rim, its word in bronze, `size`
-- its font's height: the art is 160 x 36 with the 128 x 28 body in its middle, cut
-- in nine so the corners keep their cuts and the rim its weight at any size (the
-- middle band is plain stone, from 10 to 27 down). Lit (button:SetLit) or under the
-- mouse it lights round; pressed it sinks. button:SetGlyph(key, size) puts a pad
-- button's picture before its word, the two centred together (nil takes it away).
local XS = { { "LEFT", -16, 0 }, { "LEFT", 12, 28 }, { "RIGHT", -12, 132 }, { "RIGHT", 16, 160 } }
local YS = { { "TOP", 4, 0 }, { "TOP", -6, 10 }, { "BOTTOM", 5, 27 }, { "BOTTOM", -4, 36 } }
local GLYPH_GAP = 5
function KB.Button(parent, size)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(128, 28)
	local parts = {}
	for r = 1, 3 do
		for c = 1, 3 do
			local x0, x1, y0, y1 = XS[c], XS[c + 1], YS[r], YS[r + 1]
			local t = b:CreateTexture(nil, "BACKGROUND")
			t:SetTexCoord(x0[3] / 160, x1[3] / 160, y0[3] / 36, y1[3] / 36)
			t:SetPoint("TOPLEFT", b, y0[1] .. x0[1], x0[2], y0[2])
			t:SetPoint("BOTTOMRIGHT", b, y1[1] .. x1[1], x1[2], y1[2])
			parts[#parts + 1] = t
		end
	end
	local word = b:CreateFontString(nil, "OVERLAY")
	b:SetFontString(word)
	local font = fontsOf(size)
	b:SetNormalFontObject(font[1])
	b:SetDisabledFontObject(font[2])
	local over, held, lit = false, false, false
	local glyphs, glyph = {}, nil
	local function paint()
		local on = b:IsEnabled()
		local state = on and (held and "Pushed" or (over or lit) and "Lit") or "Rest"
		for _, t in ipairs(parts) do
			t:SetTexture(ART .. "Button-" .. state .. "-1")
			t:SetDesaturated(not on)
		end
		word:SetPoint("CENTER", glyph and (glyph:GetWidth() + GLYPH_GAP) / 2 or 0, held and 0 or 1)
		if on then word:SetTextColor(unpack((over or lit) and BRONZE_LIT or BRONZE)) end
	end
	b:HookScript("OnEnter", function() over = true paint() end)
	b:HookScript("OnLeave", function() over, held = false, false paint() end)
	b:HookScript("OnMouseDown", function() held = true paint() end)
	b:HookScript("OnMouseUp", function() held = false paint() end)
	function b:SetLit(on)
		lit = on
		paint()
	end
	function b:SetGlyph(key, glyphSize)
		if glyph then glyph:Hide() end
		glyph = key and glyphs[key]
		if key and not glyph then
			glyph = KB.Glyph(b, key, glyphSize or 24)
			glyph:SetPoint("RIGHT", word, "LEFT", -GLYPH_GAP, 0)
			glyphs[key] = glyph
		end
		if glyph then glyph:Show() end
		paint()
	end
	paint()
	return b
end
