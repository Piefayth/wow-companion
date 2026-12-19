-- The controller's focus visuals on the Companion window, in the window's own
-- bronze (tools/art/make_focus_art.py): the glow round the focused window and the
-- pointer at the selected element. Blizzard's are a saturated yellow.
--
-- The glow: the window's FrameGlow (ButtonFrameTemplate's child, shown by
-- Blizzard while the window has the controller's focus) keeps its show and
-- hide; its own texture is hidden and ours drawn in its place, so ours shows
-- and hides with it. Nine pieces cut from one texture so the corners keep
-- their shape at any window size, the top edge in two runs either side of
-- the chosen tab's glow (Focus-Tab): the line runs along the rim, round the
-- chosen tab joined to it and back down as one outline. The glow lies a level
-- under the tabs (Window.lua), so the idle plaques stand in front of it.
--
-- The pointer is SmartNavigation's one shared texture. Its art (not Lua
-- state) is swapped while it points into our window and put back as it was
-- when it points anywhere else, from post-hooks on the calls that move or
-- repaint it, so Blizzard's callers stay secure. Where the page holds the whole
-- d-pad, ours is drawn clear.

local ART = [[Interface\AddOns\WowCompanion_Window\Art\%s-2]]

-- the glow texture: 128 texels, slice margins 48, the rim's outer edge 32 in
-- from its edge; 2 texels a screen pixel at the window's 1.333 px a unit
local TEX, MARGIN, INSET = 128, 48, 32
local UNIT = 2 * 4 / 3 -- texels a unit
local M, OUT = MARGIN / UNIT, INSET / UNIT -- 18 and 12 units
-- the chosen tab's glow, in units: set TAB_LEFT left of its plaque's piece
-- (Window.lua: the tab's rect, its plaque hidden while chosen) and TAB_UP
-- above it; its foot is the top edge's, M - OUT under the rim
local TAB_W, TAB_H, TAB_LEFT, TAB_UP = 96, 48, 8, 12

-- what outlives this file's second run (WC.Kept): the hooks, the event frame, K.glows (frame ->
-- dressed glow state: { tabGlow? }), K.pointers (frame -> true | idleFn), and K.saved (Blizzard's art)
local K = WC.Kept("Window/FocusArt")
K.glows = K.glows or {}
K.pointers = K.pointers or {}

local function texture(holder, stem)
	local t = holder:CreateTexture(nil, "BACKGROUND", nil, 1)
	t:SetTexture(ART:format(stem))
	return t
end

-- frame: a focusable window, its focus glow dressed once; plaque: optional chosen tab's
-- plaque piece, which the glow follows (nil for a plain rectangular glow such as WowCompanionPanel)
local function glow(frame, plaque)
	local holder = frame and frame.FrameGlow
	if not holder then return end
	local entry = K.glows[frame]
	if not entry then
		if holder.GlowTexture then holder.GlowTexture:SetAlpha(0) end
		-- Unprotected child of FrameGlow so tab-glow re-anchoring on combat tab switches
		-- never touches a protected frame (FrameGlow hosts WindowKeys' secure focus binder).
		local art = CreateFrame("Frame", nil, holder)
		art:SetAllPoints(holder)
		art:SetFrameLevel(holder:GetFrameLevel())
		local a, b = MARGIN / TEX, (TEX - MARGIN) / TEX
		local cols = { { 0, a }, { a, b }, { b, 1 } }
		local function piece(row, col)
			local t = texture(art, "Focus-Glow")
			t:SetTexCoord(cols[col][1], cols[col][2], cols[row][1], cols[row][2])
			return t
		end
		-- the box: the frame's bounds (the rim's outer edge) set out by OUT
		local function x(col, side) -- side 1 = left edge of the piece, 2 = right
			if col == 1 then return side == 1 and { "LEFT", -OUT } or { "LEFT", M - OUT } end
			if col == 2 then return side == 1 and { "LEFT", M - OUT } or { "RIGHT", OUT - M } end
			return side == 1 and { "RIGHT", OUT - M } or { "RIGHT", OUT }
		end
		local function y(row, side) -- side 1 = top, 2 = bottom
			if row == 1 then return side == 1 and { "TOP", OUT } or { "TOP", OUT - M } end
			if row == 2 then return side == 1 and { "TOP", OUT - M } or { "BOTTOM", M - OUT } end
			return side == 1 and { "BOTTOM", M - OUT } or { "BOTTOM", -OUT }
		end
		local hasTab = plaque ~= nil
		for row = 1, 3 do
			for col = 1, 3 do
				local skip = (row == 2 and col == 2) or (hasTab and row == 1 and col == 2)
				if not skip then
					local t = piece(row, col)
					local l, r, tp, bt = x(col, 1), x(col, 2), y(row, 1), y(row, 2)
					t:SetPoint("TOPLEFT", frame, tp[1] .. l[1], l[2], tp[2])
					t:SetPoint("BOTTOMRIGHT", frame, bt[1] .. r[1], r[2], bt[2])
				end
			end
		end
		entry = { art = art }
		if hasTab then
			entry.tabGlow = texture(art, "Focus-Tab")
			entry.tabGlow:SetSize(TAB_W, TAB_H)
			-- the top edge: a run from each top corner to the tab's glow
			local left, right = piece(1, 2), piece(1, 2)
			left:SetPoint("TOPLEFT", frame, "TOPLEFT", M - OUT, OUT)
			left:SetPoint("BOTTOMRIGHT", entry.tabGlow, "BOTTOMLEFT")
			right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", OUT - M, OUT)
			right:SetPoint("BOTTOMLEFT", entry.tabGlow, "BOTTOMRIGHT")
		end
		K.glows[frame] = entry
	end
	if entry.tabGlow and plaque then
		entry.tabGlow:ClearAllPoints()
		entry.tabGlow:SetPoint("TOPLEFT", plaque, "TOPLEFT", -TAB_LEFT, TAB_UP)
		-- as wide as the plaque the tab has now (the tabs share the window's width, Window.lua)
		entry.tabGlow:SetWidth((plaque:GetWidth() or (TAB_W - 2 * TAB_LEFT)) + 2 * TAB_LEFT)
	end
end

-- the pointer
local POINTER = ART:format("Focus-Pointer")
local SIZE = 24 / 0.8 -- 24 units on screen; the cursor texture is drawn at 0.8

local function forbidden(obj)
	return obj ~= nil and obj.IsForbidden and obj:IsForbidden() == true
end

local function root(button)
	local f = button
	while f do
		if K.pointers[f] ~= nil then return f end
		if forbidden(f) then return false end
		f = f.GetParent and f:GetParent()
	end
	return false
end

local function cursor()
	local nav = _G.SmartNavigation
	return nav and nav.Pointer and nav.Pointer.Icon and nav.Pointer.Icon.Cursor, nav
end

local function paintPointer()
	local tex, nav = cursor()
	-- SmartNavigation and its cursor become forbidden while anchored to a forbidden button
	-- (e.g. TradeFrame's money input); leave any saved art intact until it moves away.
	if not tex or forbidden(tex) or forbidden(nav) then return end
	local owner = root(nav.currentButton)
	if owner then
		if not K.saved then
			local r, g, b, a = tex:GetVertexColor()
			K.saved = { tex:GetAtlas(), r, g, b, a }
		end
		tex:SetTexture(POINTER)
		tex:SetTexCoord(0, 1, 0, 1)
		tex:SetSize(SIZE, SIZE)
		local idle = K.pointers[owner]
		local hidden = idle == true or (type(idle) == "function" and idle())
		tex:SetVertexColor(1, 1, 1, hidden and 0 or 1)
	elseif K.saved then
		local s = K.saved
		K.saved = nil
		if s[1] then tex:SetAtlas(s[1], true) end
		tex:SetVertexColor(s[2] or 1, s[3] or 1, s[4] or 1, s[5] or 1)
	end
end

-- Painting the texture also fires its secure post-hook.
local painting
local function sync()
	if painting then return end
	painting = true
	WC.Safely("focus art", paintPointer)
	painting = nil
end

local function watch(target, prefix, names)
	for _, name in ipairs(names) do
		if target and type(target[name]) == "function" then
			WC.KeptSecureHook(K, prefix .. name, target, name, sync)
		end
	end
end

local function hook()
	local tex, nav = cursor()
	if not nav then return end
	watch(nav, "", { "SelectButton", "ClearActiveFrames", "UpdateCursorColor",
		"SetOverrideIconAtlas", "ClearOverrideIconAtlas", "SetTargetButtonForFrame", "ShowCursor" })
	watch(nav.Pointer, "pointer", { "Show", "SetShown", "SetPoint", "SetAlpha" })
	watch(tex, "cursor", { "Show", "SetAlpha", "SetVertexColor" })
	sync()
end

if not K.events then
	K.events = CreateFrame("Frame")
	K.events:RegisterEvent("PLAYER_LOGIN")
end
K.events:SetScript("OnEvent", function() WC.Safely("focus art hook", hook) end)
-- run again after the login: the hooks take this run's functions
if IsLoggedIn() then WC.Safely("focus art hook", hook) end

WC.FocusArt = {
	-- Window.lua, Panel.lua and ShotView.lua dress their focus glow with this
	Dress = glow,
	-- Register a frame whose SmartNavigation pointer uses our bronze art; idle = true | fn()
	WatchPointer = function(frame, idle)
		if not frame then return end
		K.pointers[frame] = idle
		sync()
	end,
	-- WindowKeys.lua and Drawer.lua, as the keys or drawer change
	Sync = sync,
}
