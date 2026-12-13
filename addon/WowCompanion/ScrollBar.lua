-- The scroll bar of our windows, the chat's and the settings page's: a groove carved in
-- the stone between two bark borders, the fleur-de-lis arrows in bark over its
-- ends, a heartwood thumb riding in it, and each divider between turns joining
-- its left border. The turns' stone runs on behind it to the well's edge.
-- Drawn by tools/art/make_scrollbar_art.py. WC.ScrollBar.Build(well, scroll, edge, level) the bar,
-- WC.ScrollBar.Divider(content) a divider. With the mouse it is Blizzard's scroll bar: an arrow
-- held repeats, an arrow at its end is greyed, the thumb is dragged, a click on the groove moves a
-- view toward it.

local ART = [[Interface\AddOns\WowCompanion\Art\Scroll-]]
local VERSION = 20 -- the generator's VERSION
local function art(piece)
	return ART .. piece .. "-" .. VERSION
end

local WIDTH = 20 -- the column; the art is 32 wide over it, the groove its middle 8
-- the thumb art's opaque width (5.25 of its 32) widened to the groove floor's 7.8
local FILL = 7.8 / 5.25
-- where the thumb stops at each end: a pixel short of the groove's round end
-- at 4K (the round end's centre 24 of each 32-tall cap, radius 4)
local INSET = 20.4

WC.ScrollBar = { WIDTH = WIDTH }
-- the text keeps clear of the bar: the column and its border's art beside it
WC.ScrollBar.ROOM = WIDTH + 6

-- A divider between turns, spanning the turn's full width: the vine's left end,
-- its middle stretched, and the Joint taking it into the bar's left border. A
-- frame above the bar's column (the column is its content's level + 1), so the
-- Joint lies over the border; it scrolls with the turns, so dividers meet the
-- border at every scroll position.
function WC.ScrollBar.Divider(content)
	local rule = WC.ChildFrame("Frame", content, true)
	rule:SetHeight(16)
	rule:SetFrameLevel(content:GetFrameLevel() + 2)
	local left = WC.Style.Unsnapped(rule:CreateTexture(nil, "ARTWORK"))
	left:SetTexture(WC.Style.Vine("Left"))
	left:SetSize(32, 16)
	left:SetPoint("LEFT")
	local joint = WC.Style.Unsnapped(rule:CreateTexture(nil, "ARTWORK"))
	joint:SetTexture(art("Joint"))
	joint:SetSize(32, 16)
	joint:SetPoint("LEFT", rule, "RIGHT", -(WIDTH + 6), 0) -- its x 6 the column's left edge
	local mid = WC.Style.Run(rule, WC.Style.Vine("Mid"), false, 64)
	mid:SetHeight(16)
	mid:SetPoint("LEFT", left, "RIGHT")
	mid:SetPoint("RIGHT", joint, "LEFT")
	return rule
end

-- The bar in the well's right edge, over `scroll` (which spans the well, so the
-- turns run on behind it). `level` is the well's frame level; the scroll's
-- child sits at level + 2, the column + 3, the dividers + 4, the arrows + 6,
-- the thumb + 7. Returns the column and the two arrow buttons.
function WC.ScrollBar.Build(well, scroll, edge, level)
	local column = CreateFrame("Frame", nil, well)
	-- Shorter than the well, with the same clear stone past each tip, measured
	-- at 4K (2026-11-12: 4 left the down tip nearly on the border while the up
	-- tip stood well clear; the down arrow's art carries its shadow below it).
	column:SetPoint("TOPRIGHT", -edge, -9)
	column:SetPoint("BOTTOMRIGHT", -edge, 12)
	column:SetWidth(WIDTH)
	column:SetFrameLevel(level + 3)

	-- Scrolling on a controller without the right stick (the camera): the
	-- arrows, which the cursor reaches like any button. Each press moves most
	-- of a view; held down with the mouse, again after REPEAT_WAIT and every
	-- REPEAT_EVERY while the arrow stays pushed (Blizzard's arrows repeat).
	local REPEAT_WAIT, REPEAT_EVERY = 0.4, 0.15
	local function by(pages)
		local step = math.max(40, (scroll:GetHeight() or 200) * 0.75)
		local range = scroll:GetVerticalScrollRange()
		scroll:SetVerticalScroll(math.max(0, math.min(range, scroll:GetVerticalScroll() + pages * step)))
	end
	local function repeating(b, dir)
		b:SetScript("OnMouseDown", function(self, button)
			if button ~= "LeftButton" then return end
			self.wait, self.repeated = REPEAT_WAIT, false
			self:SetScript("OnUpdate", function(me, dt)
				if me:GetButtonState() ~= "PUSHED" then return me:SetScript("OnUpdate", nil) end
				me.wait = me.wait - dt
				if me.wait > 0 then return end
				me.wait, me.repeated = REPEAT_EVERY, true
				by(dir)
			end)
		end)
		-- let go off the arrow, no click follows to take the repeats' place
		b:SetScript("OnMouseUp", function(self)
			self:SetScript("OnUpdate", nil)
			if not self:IsMouseOver() then self.repeated = false end
		end)
		-- the press's one step, unless holding it already stepped
		b:SetScript("OnClick", function(self)
			if self.repeated then
				self.repeated = false
				return
			end
			by(dir)
		end)
	end
	local caps = {}
	for _, spec in ipairs({ { "Up", "TOP", -1 }, { "Down", "BOTTOM", 1 } }) do
		local b = CreateFrame("Button", nil, column)
		b:SetSize(32, 32)
		b:SetPoint(spec[2])
		b:SetHitRectInsets(6, 6, 0, 0) -- the column, not the art's spare width
		b:SetNormalTexture(art(spec[1] .. "-Normal"))
		b:SetPushedTexture(art(spec[1] .. "-Pushed"))
		-- glows round the arrow alone, never the groove's border
		b:SetHighlightTexture(art(spec[1] .. "-Highlight"), "ADD")
		b:SetDisabledTexture(art(spec[1] .. "-Disabled"))
		WC.Style.UnsnappedButton(b)
		b:SetFrameLevel(level + 6)
		repeating(b, spec[3])
		caps[spec[1]] = b
	end
	local groove = WC.Style.Run(column, art("Mid"), true, 8, "BACKGROUND")
	groove:SetWidth(32)
	groove:SetPoint("TOP", caps.Up, "BOTTOM")
	groove:SetPoint("BOTTOM", caps.Down, "TOP")

	-- the thumb: its round ends, its centre, and the shaft stretched between,
	-- widened to fill the groove's floor; above the caps, which would hide its ends
	local thumb = CreateFrame("Frame", nil, column)
	thumb:SetFrameLevel(level + 7)
	thumb:SetWidth(32 * FILL)
	-- the mouse takes it over the column alone, not the art's spare width over the rows
	thumb:SetHitRectInsets((32 * FILL - WIDTH) / 2, (32 * FILL - WIDTH) / 2, 0, 0)
	local function piece(name, height, point)
		local t = WC.Style.Unsnapped(thumb:CreateTexture(nil, "ARTWORK"))
		t:SetTexture(art(name))
		t:SetSize(32 * FILL, height)
		t:SetPoint(point)
		return t
	end
	local top, centre, bottom = piece("Thumb-Top", 8, "TOP"), piece("Thumb-Centre", 16, "CENTER"), piece("Thumb-Bottom", 8, "BOTTOM")
	for _, span in ipairs({ { top, centre }, { centre, bottom } }) do
		local shaft = WC.Style.Unsnapped(thumb:CreateTexture(nil, "ARTWORK"))
		shaft:SetTexture(art("Thumb-Mid"))
		shaft:SetPoint("TOPLEFT", span[1], "BOTTOMLEFT")
		shaft:SetPoint("BOTTOMRIGHT", span[2], "TOPRIGHT")
	end

	-- The mouse's: the thumb dragged with the left button (the scroll follows the pointer's travel,
	-- the groove's room being the whole range), and a click on the groove a view toward it. Neither is
	-- a stop for the controller's cursor.
	local function pointerY() return select(2, GetCursorPosition()) / column:GetEffectiveScale() end
	thumb:EnableMouse(true)
	WC.MarkIgnored(thumb)
	thumb:SetScript("OnMouseDown", function(self, button)
		if button ~= "LeftButton" then return end
		local from, at = pointerY(), scroll:GetVerticalScroll()
		self:SetScript("OnUpdate", function()
			if not IsMouseButtonDown("LeftButton") then return self:SetScript("OnUpdate", nil) end
			local travel = column:GetHeight() - 2 * INSET - self:GetHeight()
			local range = scroll:GetVerticalScrollRange()
			if travel <= 0 or range <= 0 then return end
			scroll:SetVerticalScroll(math.max(0, math.min(range, at + (from - pointerY()) * range / travel)))
		end)
	end)
	thumb:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
	local track = CreateFrame("Frame", nil, column)
	track:SetPoint("TOPLEFT", caps.Up, "BOTTOMLEFT", 6, 0)
	track:SetPoint("BOTTOMRIGHT", caps.Down, "TOPRIGHT", -6, 0)
	track:SetFrameLevel(level + 5)
	track:EnableMouse(true)
	WC.MarkIgnored(track)
	track:SetScript("OnMouseDown", function(_, button)
		if button ~= "LeftButton" then return end
		by(pointerY() > (thumb:GetTop() or 0) and -1 or 1)
	end)

	-- Its share of the groove is the share of the conversation in view, its
	-- place the scroll's: whatever moves the turns (arrows, wheel, stick), the
	-- thumb follows from here; an arrow with nowhere left to go is greyed, by its art alone: enabling
	-- or disabling a button the controller's cursor is on runs Blizzard's footer refresh as ours
	-- (SmartNavigation's OnEnable/OnDisable hooks), a fight's chat arrows too
	local function paint()
		local view = scroll:GetHeight() or 0
		local range = scroll:GetVerticalScrollRange() or 0
		local room = column:GetHeight() - 2 * INSET
		if view <= 0 or room <= 0 then return end
		local size = math.max(24, room * view / (view + range))
		local now = scroll:GetVerticalScroll()
		local at = range > 0 and math.min(1, now / range) or 0
		thumb:SetHeight(size)
		thumb:ClearAllPoints()
		thumb:SetPoint("TOP", column, "TOP", 0, -(INSET + (room - size) * at))
		caps.Up:SetNormalTexture(art("Up-" .. (now > 0 and "Normal" or "Disabled")))
		caps.Down:SetNormalTexture(art("Down-" .. (now < range and "Normal" or "Disabled")))
	end
	scroll:HookScript("OnVerticalScroll", paint)
	-- a range that shrank under the scroll (a list of fewer rows than the one
	-- scrolled through) pulls it back: the game keeps the old offset, and past
	-- the end the view is empty until a reload (Errands, 2026-12-04: 718 down a
	-- plan of 11 rows, then the front of 2, a blank list)
	scroll:HookScript("OnScrollRangeChanged", function(_, _, yrange)
		if WC.Motion and WC.Motion.Writing(scroll) then return paint() end
		yrange = math.max(0, yrange or 0)
		if scroll:GetVerticalScroll() > yrange then scroll:SetVerticalScroll(yrange) end
		paint()
	end)
	scroll:HookScript("OnSizeChanged", paint)
	column:SetScript("OnShow", paint)
	return column, caps.Up, caps.Down
end
