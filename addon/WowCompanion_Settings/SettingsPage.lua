-- dev-load: never (the settings page owns mounted frames and their registered callbacks)
-- The settings page: one column of settings rows in our window, each row one
-- controller stop (Rows.lua: left and right change it, confirm opens a
-- dropdown's menu or presses a button, up and down move between rows). The
-- page is three wells (below): the section names down the left beside
-- their rows; the rows from there to the right edge, name at the left,
-- control at the edge, the chat's vine between sections; the focused
-- row's note in the well under them, its name in gold, where Blizzard shows
-- a tooltip.
-- Owned by WowCompanion_Settings so it works without the Agent; each addon adds its own rows.
-- Shown in a window of its own (the minimap mark, Blizzard's AddOns settings)
-- or inside another frame (the Companion window's Settings tab).
--
--   WC.SettingsPage.Add(row)     row: { kind = "dropdown" | "slider" | "button" | "key" | "fact",
--                                section (its name in the names well), label and text
--                                (its note; each a string or a function giving it), order (lower
--                                first; a section goes where its first row does),
--                                off() (optional: why it cannot be changed now, nil when
--                                it can; meanwhile the row is greyed, takes no change, and
--                                its note leads with why), and by kind:
--                                options()/get()/set(name);
--                                min, max, steps, get()/set(value), format(value);
--                                button (its text, or a function giving it), onClick();
--                                key: as button, drawn as Blizzard's key-binding button;
--                                fact: value() the words in the control's place, nothing to
--                                change; read again every second while the page is shown }
--   WC.SettingsPage.Remove(section, key)   withdraw a row by its registration key (or label)
--   WC.SettingsPage.Refresh()    the rows' values and notes drawn again, for rows
--                                whose values change by themselves
--   WC.SettingsPage.Toggle(open) the page in its own window, or that window closed when open
--                                (open: never closed)
--   WC.SettingsPage.ShowIn(f)    the page inside frame f (anchored to fill it)
--   SETTINGS_FACTS(add)          register new facts together before the page reads them

local Page = {}
WC.SettingsPage = Page

local K = WC.Kept("SettingsPage")
local rows, spareDropdowns = {}, {}
K.rows = rows
local headers = {} -- section name -> its name in the names well
-- the controls 200 wide: Blizzard's 250 is for a 920-wide Settings window;
-- in ours it took half of each row and dwarfed the names
local ROW_H, GAP = 36, 24
-- the names well's width from the page's left; a row's name inset from it; every control's
-- right edge from the row's (one line down the page: a dropdown's, a button's, a fact's words, a
-- slider's value); a slider's value's column, beside its track (the two a dropdown's width)
local LABEL_X, EDGE, VALUE_W = 12, 12, 48
local FACT_X = 180 -- where a fact's long words may start
-- The names well and the controls at their widest, and as the page has them now: on a page too
-- narrow for the longest setting's name beside them, the controls give way first (down to
-- CONTROL_LEAST: a track's two caps and its thumb's travel), then the names well (down to its
-- longest section name); at Small every name was cut to a letter (fit, below). What hangs from
-- either is set again when they change (onFit).
local SPINE_WIDE, CONTROL_WIDE, CONTROL_LEAST = 170, 200, 120
local SPINE, CONTROL_W = SPINE_WIDE, CONTROL_WIDE
local fitted = {}
local function onFit(fn, list)
	list = list or fitted
	list[#list + 1] = fn
	fn()
end

local page = CreateFrame("Frame", "WowCompanionSettingsPage", UIParent)
page:Hide()

-- Three wells (WC.Style.Well), as the Chat tab is made of wells: the section
-- names down the left on the dark stone, the settings on the light stone, the
-- focused row's note under them on the dark (its name in gold), so the note
-- has a place of its own. To the page's edges; fixed while the rows scroll.
local SEAM = WC.Style.SEAM
local TITLE_TOP, TEXT_GAP, FOOT_PAD = 10, 4, 2
local FOOT = TITLE_TOP + TEXT_GAP + FOOT_PAD + 3 * WC.Style.SIZE.row
local band = CreateFrame("Frame", nil, page)
onFit(function() band:SetPoint("BOTTOMLEFT", SPINE - 2, 0) end)
band:SetPoint("BOTTOMRIGHT", 0, 0)
band:SetHeight(FOOT)
WC.Style.PageRock(page)
local function well(which, left, top, right, bottom, shade)
	local t = WC.Style.Well(page, which, shade)
	t:SetPoint("TOPLEFT", left[1], left[2], left[3], top)
	t:SetPoint("BOTTOMRIGHT", right[1], right[2], right[3], bottom)
	return t
end
-- names: the left edge to the seam; settings: the seam to the right edge,
-- down to the note's seam; the note: under the settings
local names = well("you", { page, "TOPLEFT", 0 }, 0, { page, "BOTTOMLEFT", SPINE - 2 - SEAM }, 0, WC.Style.DEEPER)
local settings = well("claude", { page, "TOPLEFT", SPINE - 2 }, 0, { band, "TOPRIGHT", 0 }, SEAM)
well("you", { band, "TOPLEFT", 0 }, 0, { band, "BOTTOMRIGHT", 0 }, 0, WC.Style.DEEPER)
onFit(function()
	names:SetPoint("BOTTOMRIGHT", page, "BOTTOMLEFT", SPINE - 2 - SEAM, 0)
	settings:SetPoint("TOPLEFT", page, "TOPLEFT", SPINE - 2, 0)
end)
-- a setting's name and the note's title in LABEL; the section names in HEAD (WC.Style.Heading)
local LABEL = WC.Style.LABEL
local bandName = band:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
bandName:SetPoint("TOPLEFT", LABEL_X, -TITLE_TOP) -- on the rows' names' line, LABEL_X and EDGE (both 12) from the note's sides
bandName:SetPoint("RIGHT", -EDGE, 0)
bandName:SetJustifyH("LEFT")
bandName:SetTextColor(unpack(LABEL))
local bandText = band:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
bandText:SetPoint("TOPLEFT", bandName, "BOTTOMLEFT", 0, -TEXT_GAP)
bandText:SetPoint("RIGHT", -EDGE, 0)
bandText:SetWordWrap(true)
bandText:SetJustifyH("LEFT")
bandText:SetJustifyV("TOP")
bandText:SetTextColor(1, 1, 1)
-- a row's label or note: a string, or a function for one that changes
local function textOf(v)
	if type(v) == "function" then return v() end
	return v
end
-- with no row under the cursor, the band is empty. Which section the cursor is in (nil: none)
-- is told on the bus, SETTINGS_WHERE: the Companion window's header says it.
local described
local function describe(row)
	described = row
	WC.Send("SETTINGS_WHERE", row and (row.section or "General"))
	if row and row.text then
		bandName:SetText(textOf(row.label))
		local why = row.off and row.off()
		bandText:SetText(why and (WC.Style.BAD .. why .. "|r\n" .. textOf(row.text)) or textOf(row.text))
	else
		bandName:SetText("")
		bandText:SetText("")
	end
	band:SetHeight(math.max(FOOT, math.ceil(bandName:GetStringHeight() + bandText:GetStringHeight()) + TITLE_TOP + TEXT_GAP + FOOT_PAD))
end

-- the rows and section names above it, in a scroll frame the controller's
-- cursor scrolls as it moves (SmartNavigation's HandleScroll), as wide
-- on the left as the wells, so the names reach the edge, and out to the
-- well's right edge so the section bands run under the chat's scroll bar
-- (WC.ScrollBar), the rows keeping clear of it as the turns do
local barWell = CreateFrame("Frame", nil, page)
barWell:SetPoint("TOPRIGHT")
barWell:SetPoint("BOTTOMRIGHT", band, "TOPRIGHT", 0, SEAM)
barWell:SetWidth(40)
local scroll = CreateFrame("ScrollFrame", nil, page)
scroll:SetPoint("TOPLEFT")
scroll:SetPoint("BOTTOMRIGHT", band, "TOPRIGHT", 0, SEAM + 3)
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(1, 1)
scroll:SetScrollChild(content)
scroll:SetScript("OnSizeChanged", function(_, w) content:SetWidth(w) end)
scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(self, delta)
	WC.Input()
	local most = math.max(0, content:GetHeight() - self:GetHeight())
	self:SetVerticalScroll(math.min(most, math.max(0, self:GetVerticalScroll() - delta * ROW_H)))
end)
-- the section names scroll with the rows but down the whole names well, past
-- the note's seam where the rows stop: their own clip, following the scroll child
local namesClip = CreateFrame("Frame", nil, page)
namesClip:SetClipsChildren(true)
namesClip:SetPoint("TOPLEFT")
onFit(function() namesClip:SetPoint("BOTTOMRIGHT", page, "BOTTOMLEFT", SPINE - 2 - SEAM, 0) end)
local heads = CreateFrame("Frame", nil, namesClip)
heads:SetAllPoints(content)
local column = WC.ScrollBar.Build(barWell, scroll, 3, page:GetFrameLevel())
WC.MarkIgnored(column)
-- each of the bar's frames' level over its column's, kept as built: the bar is
-- lifted whole (lift, below)
local barLevels = {}
local function collect(f)
	for _, child in ipairs({ f:GetChildren() }) do
		barLevels[child] = child:GetFrameLevel() - column:GetFrameLevel()
		collect(child)
	end
end
collect(column)

-- The seams between the wells are the thick vine (WC.Style.VineLine): down
-- between the names and the settings, across between the settings and the
-- note, a T where they meet; over the scrolling rows, under the scroll bar
local seams = CreateFrame("Frame", nil, page)
seams:SetAllPoints()
local down = WC.Style.Spine(seams, page, SPINE - 2 - SEAM / 2)
onFit(function()
	down:SetPoint("TOP", page, "TOPLEFT", SPINE - 2 - SEAM / 2, 0)
	down:SetPoint("BOTTOM", page, "BOTTOMLEFT", SPINE - 2 - SEAM / 2, 0)
end)
local across = CreateFrame("Frame", nil, seams)
across:SetHeight(16)
across:SetPoint("LEFT", band, "TOPLEFT", -SEAM / 2, SEAM / 2)
across:SetPoint("RIGHT", band, "TOPRIGHT", 0, SEAM / 2)
WC.Style.VineLine(across, "Thick", false, false, true)
WC.Style.VineJoin(across, "Thick", "TRightBigPlain", "LEFT")
-- the section joints' frame: each joint carries its own stretch of the spine,
-- which near the page's top or foot reached past the spine's end, up through
-- the floor to the title rule (seen on screen, 2026-11-13); cut to the spine,
-- short of the spine's covers (WC.Style.SpineCovers)
local joins = CreateFrame("Frame", nil, seams)
joins:SetClipsChildren(true)
joins:SetPoint("LEFT", page)
joins:SetPoint("RIGHT", page)

local capped = WC.Style.SpineCovers(seams, down)
joins:SetPoint("TOP", down, 0, -WC.Style.COVER_CUT)
joins:SetPoint("BOTTOM", down, 0, WC.Style.COVER_CUT)

-- One setting: a row from the names well to the right edge, its name at the left
-- and its control at the edge; the row is the one stop, the cursor just left
-- of its name. While the cursor or the mouse is on it, its control lights
-- (r.OnRowLit, set by each kind; Rows.lua): no shade of its own. The control
-- inside is out of the cycle, as in Blizzard's Settings.
local making -- the row frame being made now: hidden when its making fails (makeRows)
local function settingRow(row, step, prompt)
	local r = CreateFrame("Button", nil, content)
	making = r
	r.fit, r.refresh = {}, {}
	r:SetPoint("RIGHT", content, "RIGHT", -WC.ScrollBar.ROOM, 0)
	r:SetHeight(ROW_H)
	local fs = r:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	fs:SetPoint("LEFT", LABEL_X, WC.Style.Line(WC.Style.SIZE.row))
	onFit(function() fs:SetPoint("RIGHT", r, "RIGHT", -(CONTROL_W + VALUE_W + EDGE + 12), 0) end, r.fit)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	fs:SetTextColor(unpack(LABEL))
	local function name() fs:SetText(textOf(row.label)) end
	r.refresh[1] = function()
		name()
		r:SetAlpha(row.off and row.off() and 0.5 or 1)
	end
	r.refresh[1]()
	r:SetScript("OnEnter", function() describe(row) end)
	r.OnRowFocus = function() describe(row) end
	WC.SetCursorAnchor(r, LABEL_X - 4)
	WC.RowStop(r, step, prompt)
	r.name = fs
	return r
end
-- the control against the right edge; a slider's track leaves its value's column
local function place(r, control, value)
	control:SetPoint("RIGHT", r, "RIGHT", -(EDGE + (value and VALUE_W or 0)), 0)
end

-- The controls in the chat's language (WC.Style.Control), values in washed
-- bronze. Each draws over the Blizzard control it stands in for, which stays
-- (invisible) for its logic and its menu.
local controlArt = WC.Style.Control
local FILL = 7.8 / 5.25 -- the thumb widened to the groove's floor, as the chat's

-- an arrow cap (Choice- or Slide-), a button of ours with the art's states
local function cap(parent, kind, side, w, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, 32)
	local base = kind .. "-" .. side .. "-"
	b:SetNormalTexture(controlArt(base .. "Normal"))
	b:SetPushedTexture(controlArt(base .. "Pushed"))
	b:SetHighlightTexture(controlArt(base .. "Highlight"), "ADD")
	b:SetDisabledTexture(controlArt(base .. "Disabled"))
	WC.Style.UnsnappedButton(b)
	b:SetScript("OnClick", onClick)
	return b
end
-- both arrows lit as under the mouse, for the row holding the cursor (an
-- arrow greyed at its end stays grey)
local function lightCaps(r, less, more)
	r.OnRowLit = function(on)
		for _, b in ipairs({ less, more }) do
			if on then b:LockHighlight() else b:UnlockHighlight() end
		end
	end
end
-- the run between two caps (WC.Style.Run: its art, 8 units long, repeated)
local function between(parent, piece, left, right)
	local t = WC.Style.Run(parent, controlArt(piece), false, 8)
	t:SetHeight(32)
	t:SetPoint("LEFT", left, "RIGHT")
	t:SetPoint("RIGHT", right, "LEFT")
	return t
end
local function bronze(parent)
	local fs = parent:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	fs:SetTextColor(unpack(WC.Style.BRONZE))
	return fs
end

-- A choice from a list: the fleur arrows joined to a carved slot holding the
-- value. Under it, invisible, Blizzard's dropdown with steppers
-- (SettingsDropdownWithButtonsTemplate's own): its menu is the game's, opened
-- the way their gamepad footer does (MouseDown, MouseUp), and anchored to it.
-- A pick does not refresh their steppers by itself (Settings re-inits on every
-- change), so each pick signals the dropdown again.
local function dropdown(row)
	local control
	local r = settingRow(row, function(dir)
		if dir < 0 then control.DecrementButton:Click() else control.IncrementButton:Click() end
	end, "Change")
	control = CreateFrame("Frame", nil, r, "Metal2DropdownWithSteppersAndLabelTemplate")
	local dd = control.Dropdown
	-- as wide as a slider and its value together, so both start at one line
	-- and end at the edge
	onFit(function()
		dd:SetWidth(CONTROL_W + VALUE_W - 50)
		control:SetSize(CONTROL_W + VALUE_W, 26)
	end, r.fit)
	place(r, control)
	control:SetAlpha(0)
	local face = CreateFrame("Frame", nil, r)
	face:SetAllPoints(control)
	face:SetFrameLevel(control:GetFrameLevel() + 5)
	local less = cap(face, "Choice", "Left", 40, function() control.DecrementButton:Click() end)
	less:SetPoint("LEFT")
	local more = cap(face, "Choice", "Right", 40, function() control.IncrementButton:Click() end)
	more:SetPoint("RIGHT")
	between(face, "Choice-Mid", less, more)
	local value = bronze(face)
	value:SetPoint("LEFT", less, "RIGHT", 2, 0)
	value:SetPoint("RIGHT", more, "LEFT", -2, 0)
	-- one line, cut with "..." when a value (a long mic name) is wider than the box
	value:SetWordWrap(false)
	value:SetMaxLines(1)
	-- the value and the arrows from the row itself: an arrow greys at its end
	local function paint()
		local names, at = row.options(), 0
		for i, name in ipairs(names) do if name == row.get() then at = i end end
		value:SetText(textOf(row.get()) or "")
		less:SetEnabled(at > 1)
		more:SetEnabled(at > 0 and at < #names)
	end
	dd:SetupMenu(function(_, root)
		local set = row.set
		for _, name in ipairs(row.options()) do
			root:CreateRadio(name, function(n) return row.set == set and n == row.get() end, function(n)
				if row.set == set then set(n) dd:SignalUpdate() end
			end, name)
		end
	end)
	dd:RegisterCallback(DropdownButtonMixin.Event.OnUpdate, paint, face)
	r.refresh[#r.refresh + 1] = function() dd:GenerateMenu() paint() end
	control:SetSteppersShown(true)
	WC.MarkIgnored(control)
	WC.MarkIgnored(face)
	face:SetScript("OnShow", paint)
	paint()
	lightCaps(r, less, more)
	r.openChoices = function()
		if row.off and row.off() then return end
		local list, set = {}, row.set
		for _, name in ipairs(row.options() or {}) do
			local mark = name == row.get() and "* " or ""
			list[#list + 1] = { mark .. tostring(name), function()
				if row.set ~= set then return end
				set(name)
				dd:SignalUpdate()
				paint()
			end }
		end
		if #list > 0 and WC.ShowMenu then WC.ShowMenu(list, r) end
	end
	r:SetScript("OnClick", function() dd:MouseDown() dd:MouseUp() end)
	return r
end

-- A number in a range: the scroll bar on its side, the heartwood thumb riding
-- its groove, the value after it in bronze. Under it, invisible, Blizzard's
-- slider with steppers keeps the value; left and right step it as their
-- footer does (OnStepperClicked), and with the mouse the track is dragged.
local function slider(row)
	local s
	local r = settingRow(row, function(dir) s:OnStepperClicked(dir > 0) end, "Adjust")
	s = CreateFrame("Frame", nil, r, "MinimalSliderWithSteppersTemplate")
	place(r, s, true) -- beside its track, its value's column: together a dropdown's width
	s:Init(row.get(), row.min, row.max, row.steps, {})
	s:SetAlpha(0)
	local face = CreateFrame("Frame", nil, r)
	face:SetHeight(32)
	face:SetPoint("RIGHT", r, "RIGHT", -(EDGE + VALUE_W), 0)
	face:SetFrameLevel(s:GetFrameLevel() + 5)
	local less = cap(face, "Slide", "Left", 32, function() s:OnStepperClicked(false) end)
	less:SetPoint("LEFT")
	local more = cap(face, "Slide", "Right", 32, function() s:OnStepperClicked(true) end)
	more:SetPoint("RIGHT")
	between(face, "Slide-Mid", less, more)
	local thumb = face:CreateTexture(nil, "OVERLAY")
	thumb:SetTexture(controlArt("Slide-Thumb"))
	thumb:SetSize(36, 32 * FILL)
	local value = bronze(face)
	value:SetPoint("RIGHT", r, "RIGHT", -EDGE, 0)
	value:SetJustifyH("RIGHT")
	-- the thumb's travel: between the groove's round ends (8 into each cap),
	-- as the chat's stops a pixel short of them
	local INSET = 24
	local function paint(v)
		v = v or row.get()
		local span = math.max(1, row.max - row.min)
		local frac = math.min(1, math.max(0, (v - row.min) / span))
		local room = CONTROL_W - 2 * INSET - 36
		thumb:ClearAllPoints()
		thumb:SetPoint("CENTER", face, "LEFT", INSET + 18 + room * frac, 0)
		value:SetText(row.format and row.format(v) or tostring(v))
		less:SetEnabled(v > row.min)
		more:SetEnabled(v < row.max)
	end
	s:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, v)
		-- an off row's value stays where it is
		if row.off and row.off() then
			if v ~= row.get() then s:SetValue(row.get()) end
			return
		end
		row.set(v)
		paint(v)
	end, s)
	WC.MarkIgnored(s)
	WC.MarkIgnored(face)
	face:SetScript("OnShow", function() paint() end)
	-- with the mouse the track is a slider: pressed or dragged, the thumb to the pointer, at the
	-- row's steps
	face:EnableMouse(true)
	face:SetScript("OnMouseDown", function(self, button)
		if button ~= "LeftButton" then return end
		-- the track where it stood at the press, in screen pixels: a value that rescales the page
		-- (Window scale) moves the track under the pointer, and read afresh it hunted between steps
		local k = self:GetEffectiveScale()
		local left = (self:GetLeft() or 0) * k
		local function toPointer()
			local x = (GetCursorPosition() - left) / k
			local frac = math.min(1, math.max(0, (x - INSET - 18) / (CONTROL_W - 2 * INSET - 36)))
			local step = (row.max - row.min) / row.steps
			s:SetValue(row.min + math.floor(frac * row.steps + 0.5) * step)
		end
		toPointer()
		self:SetScript("OnUpdate", function()
			if IsMouseButtonDown("LeftButton") then toPointer() else self:SetScript("OnUpdate", nil) end
		end)
	end)
	face:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
	onFit(function()
		s:SetWidth(CONTROL_W)
		face:SetWidth(CONTROL_W)
		paint()
	end, r.fit)
	lightCaps(r, less, more)
	return r
end

-- An action: our button (WC.Style.Button) where the other rows have their
-- control (as Blizzard's SettingsButtonControlTemplate places theirs), its
-- right end on the other controls' line; confirm on the row presses it.
local function button(row)
	local r = settingRow(row)
	local b = WC.Style.Button(r)
	b:SetPoint("RIGHT", r, "RIGHT", -EDGE, 0)
	local function fill()
		b:SetLabel(textOf(row.button))
		b:SetScript("OnClick", row.onClick)
		r:SetScript("OnClick", row.onClick)
	end
	fill()
	r.refresh[#r.refresh + 1] = fill
	r.OnRowLit = function(on) b:SetLit(on) end
	WC.MarkIgnored(b)
	return r
end

-- A key binding: the choice's carved slot closed at both ends, no arrows (it is
-- set by pressing), holding the key as the game shows it, by its icon.
local function key(row)
	local r = settingRow(row)
	local b = CreateFrame("Button", nil, r)
	b:SetHeight(32)
	place(r, b)
	local left = WC.Style.Unsnapped(b:CreateTexture(nil, "ARTWORK"))
	left:SetTexture(controlArt("Choice-Left-Closed"))
	left:SetSize(16, 32)
	left:SetPoint("LEFT")
	local right = WC.Style.Unsnapped(b:CreateTexture(nil, "ARTWORK"))
	right:SetTexture(controlArt("Choice-Right-Closed"))
	right:SetSize(16, 32)
	right:SetPoint("RIGHT")
	local mid = between(b, "Choice-Mid", left, right)
	-- lit: the focus glow round the slot, as the arrows' (make_control_art.py),
	-- and its word in the lit bronze
	local glow = {}
	-- (the ends' glow 4 wider than the ends, reaching past the slot)
	for i, piece in ipairs({ { left, "Choice-Left-Closed", "RIGHT" }, { mid, "Choice-Mid" }, { right, "Choice-Right-Closed", "LEFT" } }) do
		local g = b:CreateTexture(nil, "OVERLAY")
		g:SetTexture(controlArt(piece[2] .. "-Highlight"))
		if piece[3] then
			g:SetSize(20, 32)
			g:SetPoint(piece[3], piece[1])
		else
			g:SetAllPoints(piece[1])
		end
		g:SetBlendMode("ADD")
		g:Hide()
		glow[i] = g
	end
	local word = bronze(b)
	b:SetFontString(word)
	word:SetPoint("CENTER")
	-- as wide as what it holds, its right end on the other controls' line
	local function fill()
		b:SetText(textOf(row.button))
		b:SetWidth(word:GetStringWidth() + 2 * 16 + 16)
	end
	fill()
	r.refresh[#r.refresh + 1] = fill
	local function click() if row.onClick then row.onClick() end end
	b:SetScript("OnClick", click)
	r:SetScript("OnClick", click)
	r.OnRowLit = function(on)
		for _, g in ipairs(glow) do g:SetShown(on) end
		word:SetTextColor(unpack(on and WC.Style.BRONZE_LIT or WC.Style.BRONZE))
	end
	WC.MarkIgnored(b)
	return r
end
-- A fact (the companion's state, a problem): its name as wide as its words, the value
-- in the rest of the row on one line, against the controls' edge (the note can hold
-- the whole of a long one); a stop still, so the note is read
local function fact(row)
	local r = settingRow(row)
	r.name:ClearAllPoints()
	r.name:SetPoint("LEFT", LABEL_X, 0)
	local value = bronze(r)
	-- a fact's words end on the controls' edge; long ones start on one line, never ragged after
	-- their names
	value:SetPoint("LEFT", r, "LEFT", FACT_X, 0)
	value:SetPoint("RIGHT", r, "RIGHT", -EDGE, 0)
	value:SetJustifyH("RIGHT")
	value:SetWordWrap(false)
	r.readFact = function()
		r.name:SetText(textOf(row.label))
		value:SetText(row.value() or "")
	end
	return r
end
local KINDS = { dropdown = dropdown, slider = slider, button = button, key = key, fact = fact }

-- a section's name in the names well, right-aligned beside its first row, and the
-- divider over the section (shown for every section but the first), from the
-- spine between the wells to the backing's right edge
local function header(name)
	if headers[name] then return headers[name] end
	local h = WC.Style.Heading(heads)
	onFit(function() h:SetWidth(SPINE - 24) end)
	h:SetJustifyH("RIGHT")
	h:SetText(name)
	-- grown out of the thick spine between the wells, forged into it
	-- (WC.Style.VineJoin). The joint is the seams' (joins: over the spine, following
	-- the divider), never the scroll child's: what a scroll frame holds draws
	-- at the scroll frame's level, under the spine whatever its own level, and
	-- the spine then cut across every joint (seen on screen, 2026-11-12)
	-- every other section on the dark stone
	h.band = content:CreateTexture(nil, "BACKGROUND")
	WC.Style.Stone(h.band, "you")
	h.divider = CreateFrame("Frame", nil, content)
	h.divider:SetHeight(16)
	WC.Style.VineLine(h.divider, "", false, false, true)
	h.join = CreateFrame("Frame", nil, joins)
	h.join:SetSize(1, 1)
	h.join:SetPoint("CENTER", h.divider, "LEFT")
	WC.Style.VineJoin(h.join, "Thick", "TRightFromMediumPlain", "CENTER")
	headers[name] = h
	return h
end

local function sectionOf(e) return e.row.section end
local function identOf(e) return e.row.section .. ":" .. e.row.key end

-- While hidden, defer sorting until either host or the page provider needs the rows.
local sections
local function orderRows()
	if sections then return sections end
	local first = {}
	for _, e in ipairs(rows) do
		local s = sectionOf(e)
		e.order = textOf(e.row.order) or 50
		first[s] = math.min(first[s] or math.huge, e.order)
	end
	table.sort(rows, function(a, b)
		local sa, sb = sectionOf(a), sectionOf(b)
		if first[sa] ~= first[sb] then return first[sa] < first[sb] end
		if sa ~= sb then return sa < sb end
		if a.order ~= b.order then return a.order < b.order end
		return a.row.key < b.row.key
	end)
	sections = first
	return first
end
-- The vines and the scroll bar over the shadows of whatever window shows the page (WC.Style.OVER_SHADE),
-- so the vines' joints read as joined; set on each show, as the page is moved into another frame,
-- which resets levels set before
local function lift()
	local base = page:GetFrameLevel() + WC.Style.OVER_SHADE
	-- the joints, the spine over them
	seams:SetFrameLevel(base)
	joins:SetFrameLevel(base)
	down:SetFrameLevel(base + 1)
	for _, h in pairs(headers) do h.join:SetFrameLevel(joins:GetFrameLevel()) end
	across:SetFrameLevel(base + 2)
	capped:SetFrameLevel(base + 3)
	column:SetFrameLevel(base + 4)
	for f, over in pairs(barLevels) do f:SetFrameLevel(base + 4 + over) end
end
-- the joints, outside the scroll frame, shown only while their divider is
-- shown and inside it; a section's name only while its line is inside the rows' cut (the names
-- well runs on down beside the note, where a name stood beside no row)
local function joints()
	local top, bottom = scroll:GetTop(), scroll:GetBottom()
	for _, h in pairs(headers) do
		local y = h.divider:IsShown() and top and select(2, h.divider:GetCenter())
		h.join:SetShown(y and y <= top and y >= bottom or false)
		-- by its first line: a name on two lines (a narrow well) is still beside its row
		local foot = h:GetTop() and (h:GetTop() - 14)
		h:SetAlpha((not foot or not bottom or foot >= bottom) and 1 or 0)
	end
end
scroll:HookScript("OnVerticalScroll", joints)
-- the names well and the controls as wide as the page lets them be with the longest setting's
-- name whole (a fact's name is as wide as its words: its value gives way)
local probe = WC.Style.Heading(page)
probe:Hide()
local function fit()
	local w = page:GetWidth()
	if not w or w < 10 then return end
	local name, head = 0, 0
	for _, e in ipairs(rows) do
		if e.frame and e.row.kind ~= "fact" then name = math.max(name, e.frame.name:GetUnboundedStringWidth()) end
	end
	-- a section's name may stand on two lines: the names well as narrow as its longest word
	for name, h in pairs(headers) do
		if h:IsShown() then
			for word in name:gmatch("%S+") do
				probe:SetText(word)
				head = math.max(head, probe:GetUnboundedStringWidth())
			end
		end
	end
	-- a row runs from the names well to the scroll bar's room; its name from LABEL_X to its control
	local short = math.max(0, name - (w - (SPINE_WIDE - 2) - WC.ScrollBar.ROOM - LABEL_X - (CONTROL_WIDE + VALUE_W + EDGE + 12)))
	local control = math.max(CONTROL_LEAST, CONTROL_WIDE - short)
	short = short - (CONTROL_WIDE - control)
	local spine = math.max(math.min(SPINE_WIDE, head + 30), SPINE_WIDE - short)
	if spine == SPINE and control == CONTROL_W then return end
	SPINE, CONTROL_W = spine, control
	for _, fn in ipairs(fitted) do fn() end
	for _, e in ipairs(rows) do
		if e.frame then for _, fn in ipairs(e.frame.fit) do fn() end end
	end
end
-- the rows running on under the page's foot fade into it (a row cut through its control read as broken)
local fade = CreateFrame("Frame", nil, page)
fade:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT")
fade:SetHeight(24)
onFit(function() fade:SetPoint("BOTTOMLEFT", scroll, "BOTTOMLEFT", SPINE - 2, 0) end)
do
	local art = fade:CreateTexture(nil, "OVERLAY")
	art:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	art:SetAllPoints()
end
local function fading()
	fade:SetFrameLevel(scroll:GetFrameLevel() + 10)
	fade:SetShown(scroll:GetVerticalScroll() < content:GetHeight() - scroll:GetHeight() - 1)
end
scroll:HookScript("OnVerticalScroll", fading)
local function makeRows()
	for i = #rows, 1, -1 do
		local e = rows[i]
		if not e.frame then
			making = nil
			local ok, made = pcall(KINDS[e.row.kind], e.row)
			if ok then e.frame = made
			else
				table.remove(rows, i)
				sections = nil
				if making then making:Hide() end
				geterrorhandler()(("settings row %s: %s"):format(e.row.key, tostring(made)))
			end
			making = nil
		end
	end
end
local function layout()
	fit()
	local y, section, open, count = 6, nil, nil, 0
	-- a section's band from the divider over it to the one under it
	local function close(bottom)
		if not open then return end
		open.band:ClearAllPoints()
		open.band:SetPoint("TOPLEFT", content, "TOPLEFT", SPINE - 2, -open.top)
		open.band:SetPoint("BOTTOMRIGHT", content, "TOPRIGHT", 0, -bottom)
		open.band:SetShown(count % 2 == 0)
	end
	for _, e in ipairs(rows) do
		if e.frame then
			local s = sectionOf(e)
			if s ~= section then
				local h = header(s)
				close(y + GAP / 2)
				if section then y = y + GAP end
				count = count + 1
				h.top = section and (y - GAP / 2) or -7
				open = h
				h.divider:SetShown(section ~= nil)
				h.divider:ClearAllPoints()
				h.divider:SetPoint("LEFT", content, "TOPLEFT", SPINE - 2 - SEAM / 2, -y + GAP / 2)
				h.divider:SetPoint("RIGHT", content, "TOPRIGHT", 0, -y + GAP / 2)
				section = s
				-- on its first row's name's baseline
				h:SetPoint("TOPRIGHT", content, "TOPLEFT", SPINE - 18, -y - 12)
			end
			e.y = y
			e.frame:SetPoint("TOPLEFT", SPINE - 2, -y)
			y = y + ROW_H
		end
	end
	close(math.max(y + GAP / 2, scroll:GetHeight() or 0))
	content:SetHeight(math.max(y, 1))
	fading()
	lift()
	joints()
	C_Timer.After(0, joints) -- once the new layout's positions are resolved
end
local function resize()
	if not page:IsVisible() then return end
	layout()
	if K.padHost and not WC.Mouse() then Page.PadFocus(K.padHost) end
end
page:SetScript("OnSizeChanged", resize)
-- Read the whole set together, including positions shifted by a new problem.
local function readFacts()
	for _, e in ipairs(rows) do
		if e.frame and e.frame.readFact then WC.Safely("a settings fact", e.frame.readFact) end
	end
	if described and described.kind == "fact" then describe(described) end
end
local function populate()
	makeRows()
	local first = orderRows()
	for name, h in pairs(headers) do
		h:SetShown(first[name] ~= nil)
		if not first[name] then h.top = nil h.band:Hide() h.divider:Hide() end
	end
	readFacts()
end
local since = 0
page:SetScript("OnHide", function()
	WC.MountRows(nil)
	Page.PadBlur()
	if K.padHost and K.padHost.clearAnchor and not page:IsShown() then K.padHost.clearAnchor() end
end)

local padLit
local function withdraw(section, key)
	for i, e in ipairs(rows) do
		local row = e.row
		if row.section == section and row.key == key then
			table.remove(rows, i)
			if described == row then describe(nil) end
			if e.frame then
				if padLit == e.frame then Page.PadBlur() end
				e.frame:Hide()
				-- Reuse dropdowns as conversations are archived and restored.
				if row.kind == "dropdown" then spareDropdowns[#spareDropdowns + 1] = e end
			end
			for k in pairs(row) do row[k] = nil end
			return true
		end
	end
end
local function arrange()
	if page:IsVisible() then
		populate()
		resize()
	end
end
function Page.Remove(section, key)
	if withdraw(section, key) then
		sections = nil
		arrange()
	end
end
local function register(definition)
	local section = definition.section or "General"
	local key = definition.key or assert(type(definition.label) == "string" and definition.label)
	withdraw(section, key)
	local e = definition.kind == "dropdown" and table.remove(spareDropdowns) or { row = {} }
	local row = e.row
	for k, v in pairs(definition) do row[k] = v end
	row.key, row.section = key, section
	for _, verb in ipairs({ "set", "onClick" }) do
		local fn = definition[verb]
		if fn then
			local function run(...)
				if row[verb] == run and not (row.off and row.off()) then return fn(...) end
			end
			row[verb] = run
		end
	end
	rows[#rows + 1] = e
	sections = nil
	if e.frame then
		for _, refresh in ipairs(e.frame.refresh) do refresh() end
		e.frame:Show()
	end
end
function Page.Add(definition)
	register(definition)
	arrange()
end

-- Collect new facts before walking the rows. In combat only existing controls can update.
local function collectFacts()
	if not InCombatLockdown() then WC.Send("SETTINGS_FACTS", register) end
end
page:SetScript("OnUpdate", function(_, elapsed)
	since = since + elapsed
	if since < 1 then return end
	since = 0
	collectFacts()
	if sections then readFacts() else arrange() end
end)
-- how many rows were added (wowsim load-all --again asks it: a second run adds none)
function Page.Count() return #rows end

function Page.Refresh()
	sections = nil
	arrange()
	for _, e in ipairs(rows) do
		if e.frame then
			for _, refresh in ipairs(e.frame.refresh) do WC.Safely("a settings row's refresh", refresh) end
		end
	end
	if described then describe(described) end
end

-- Companion Settings pad controller: walks rows by stable identity, scrolls them into view,
-- moves the window's cursorAnchor onto the active row (keeping the bronze pointer visible on
-- fact rows too), steps sliders/dropdowns left/right, and opens dropdowns in WC.Drawer.
local function currentIndex()
	if K.padIdent then
		for i, e in ipairs(rows) do
			if identOf(e) == K.padIdent then return i end
		end
	end
	return #rows > 0 and 1 or nil
end
local function scrollToRow(e)
	if not (e and e.y) then return end
	local viewH = scroll:GetHeight() or 0
	if viewH <= 0 then return end
	local top = scroll:GetVerticalScroll() or 0
	local most = math.max(0, (content:GetHeight() or 0) - viewH)
	local padBottom = 24
	if e.y < top then
		scroll:SetVerticalScroll(math.max(0, math.min(most, e.y - 6)))
	elseif e.y + ROW_H + padBottom > top + viewH then
		scroll:SetVerticalScroll(math.max(0, math.min(most, e.y + ROW_H + padBottom - viewH)))
	end
end
local function setPadLit(frame)
	if padLit == frame then return end
	if padLit and padLit.OnRowLit then padLit.OnRowLit(false) end
	padLit = frame
	if padLit and padLit.OnRowLit then padLit.OnRowLit(true) end
end
local function focusEntry(e, host)
	if not e then
		setPadLit(nil)
		describe(nil)
		return
	end
	K.padIdent = identOf(e)
	setPadLit(not WC.Mouse() and e.frame or nil)
	scrollToRow(e)
	describe(e.row)
	if host and host.setAnchor then host.setAnchor(LABEL_X - 4, e.frame) end
end
function Page.PadFocus(host)
	K.padHost = host or K.padHost
	local idx = currentIndex()
	focusEntry(idx and rows[idx] or nil, K.padHost)
end
function Page.PadBlur()
	setPadLit(nil)
end
function Page.PadMove(dx, dy, host)
	K.padHost = host or K.padHost
	local idx = currentIndex()
	if not idx then return end
	if dy and dy ~= 0 then
		local nextIdx = math.max(1, math.min(#rows, idx + dy))
		focusEntry(rows[nextIdx], K.padHost)
		return
	end
	if dx and dx ~= 0 then
		local e = rows[idx]
		if e and e.frame and e.frame.rowStep and not (e.row.off and e.row.off()) then
			e.frame.rowStep(dx)
			describe(e.row)
		end
	end
end
function Page.PadCrossDown()
	local idx = currentIndex()
	local e = idx and rows[idx]
	if not e or (e.row.off and e.row.off()) then return nil end
	if e.frame and e.frame.openChoices then
		e.frame.openChoices()
		return "plain"
	end
	if e.row.onClick then
		e.row.onClick()
		return "plain"
	end
	return nil
end
function Page.PadPrompts()
	local out = {}
	local idx = currentIndex()
	local e = idx and rows[idx]
	if e and not (e.row.off and e.row.off()) then
		if e.frame and e.frame.rowStep then
			out[#out + 1] = { "DIRPADHORIZONTAL", e.frame.rowPrompt or "Change" }
		end
		if e.frame and e.frame.openChoices then
			out[#out + 1] = { "PAD1", "Open" }
		elseif e.row.onClick then
			out[#out + 1] = { "PAD1", "Select" }
		end
	end
	out[#out + 1] = { "PAD2", "Close" }
	return out
end

function Page.ScrollTo(section)
	if not section then return end
	local want = section:lower()
	for name, h in pairs(headers) do
		if name:lower() == want and h.top then
			local most = math.max(0, (content:GetHeight() or 0) - (scroll:GetHeight() or 0))
			scroll:SetVerticalScroll(math.max(0, math.min(most, h.top)))
			for _, e in ipairs(rows) do
				if sectionOf(e):lower() == want then
					focusEntry(e, K.padHost)
					break
				end
			end
			return
		end
	end
end

-- Expose Settings sections and rows through Core's shared WC.Pages address registry.
if WC.Pages and WC.Pages.Register then
	local function callText(v)
		if type(v) == "function" then
			local ok, out = pcall(v)
			return ok and out or nil
		end
		return v
	end
	local function groupedSections()
		if not page:IsVisible() then
			collectFacts()
			orderRows()
		end
		local by, order = {}, {}
		for _, e in ipairs(rows) do
			local s = sectionOf(e)
			if not by[s] then
				by[s] = {}
				order[#order + 1] = s
			end
			by[s][#by[s] + 1] = e.row
		end
		return order, by
	end
	local function rowValue(r)
		if r.kind == "fact" then return callText(r.value) or "" end
		if r.kind == "dropdown" then return callText(r.get) or "" end
		if r.kind == "slider" then
			local v = callText(r.get)
			if v == nil then return "" end
			if r.format then
				local ok, out = pcall(r.format, v)
				return ok and out or tostring(v)
			end
			return tostring(v)
		end
		if r.kind == "key" or r.kind == "button" then return callText(r.button) or "" end
		return ""
	end
	WC.Pages.Register("settings", {
		tab = "Settings",
		build = function(parsed)
			local order, by = groupedSections()
			if parsed.kind == "front" then
				local items = {}
				for i, sec in ipairs(order) do
					local row = {
						kind = "door",
						key = "settings:sec:" .. sec,
						name = sec,
						right = tostring(#by[sec]),
						dest = WC.Row.To("settings:" .. sec),
					}
					if i == 1 then row.label = "SETTINGS" end
					items[#items + 1] = row
				end
				return { address = "settings", title = "Settings", tab = "Settings", lines = {}, items = items, hasLive = false }
			end
			local want = (parsed.arg or ""):lower()
			local matched
			for _, sec in ipairs(order) do
				if sec:lower() == want then matched = sec break end
			end
			if not matched then
				return {
					address = parsed.raw, title = parsed.arg or "Settings", tab = "Settings",
					lines = { { kind = "head", text = "SETTINGS" }, { text = parsed.arg or "Section", value = "none", kind = "dim" } },
					items = {}, hasLive = false,
				}
			end
			local lines, items = { { kind = "head", text = matched:upper() } }, {}
			local hasLive = false
			local firstCmd = true
			for i, r in ipairs(by[matched]) do
				local label = callText(r.label) or ("Row " .. i)
				local off = r.off and callText(r.off) or nil
				if r.kind == "button" and r.onClick then
					local row = {
						kind = "command",
						key = "settings:btn:" .. matched .. ":" .. r.key,
						name = label,
						detail = off or callText(r.text),
						right = callText(r.button) or "",
						action = { cant = off and "Off" or nil, words = callText(r.button) or label, fn = r.onClick },
					}
					if firstCmd then row.label, firstCmd = "ACTIONS", false end
					items[#items + 1] = row
				else
					local val = rowValue(r)
					if r.kind == "fact" then hasLive = true end
					lines[#lines + 1] = {
						text = label,
						value = tostring(val or ""),
						kind = off and "dim" or nil,
					}
				end
			end
			return { address = "settings:" .. matched, title = matched, tab = "Settings", lines = lines, items = items, hasLive = hasLive }
		end,
		canTab = function() return not WC.InCombat() end,
		openTab = function(parsed)
			if WC.InCombat() then return false end
			if not WC.Pages.ShowTab("Settings") then Page.Toggle(true) end
			if parsed.arg then C_Timer.After(0, function() Page.ScrollTo(parsed.arg) end) end
			return true
		end,
	})
end

-- Each host mounts the page on show. Build the controls before revealing them to the cursor.
function Page.ShowIn(frame, host)
	Page.PadBlur()
	K.padHost = host
	page:SetParent(frame)
	page:ClearAllPoints()
	page:SetAllPoints()
	describe(nil)
	since = 0
	collectFacts()
	populate()
	layout()
	WC.MountRows(not host and rows or nil)
	page:Show()
	if host then Page.PadFocus(host) end
end

-- Its own window, a UI panel the controller's focus cycle reaches, in
-- Blizzard's panel art.
local function buildWindow()
	local made, f = pcall(CreateFrame, "Frame", "WowCompanionSettings", UIParent, "ButtonFrameTemplate")
	if not made or not f then f = CreateFrame("Frame", "WowCompanionSettings", UIParent) end
	f:SetSize(560, 360)
	f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
	f:SetFrameStrata("DIALOG")
	f:SetClampedToScreen(true)
	f:Hide()
	WC.Style.NoPortrait(f)
	if f.SetTitle then f:SetTitle("WoW Companion settings") end
	if f.CloseButton then f.CloseButton:SetScript("OnClick", function() WC.HidePanel(f) end) end
	-- the page on the inset's floor, its wells to the floor's edges
	local inset = f.Inset or f
	local FLOOR = 3 -- the inset's floor, under its border's inner edge, which fades out over it
	local well = CreateFrame("Frame", nil, inset)
	well:SetPoint("TOPLEFT", FLOOR, -FLOOR)
	well:SetPoint("BOTTOMRIGHT", -FLOOR, FLOOR)
	WC.MarkFocusable(f)
	if UIPanelWindows then
		UIPanelWindows["WowCompanionSettings"] = { area = "left", pushable = 1, whileDead = 1, allowOtherPanels = 1 }
	end
	f:SetScript("OnShow", function() Page.ShowIn(well) end)
	f:SetScript("OnHide", function(self) WC.FrameHidden(self) end)
	return f
end

-- open: open it, never close it (Blizzard's AddOns entry)
function Page.Toggle(open)
	if K.window and WC.PanelShown(K.window) then
		if not open then WC.HidePanel(K.window) end
		return
	end
	if WC.InCombat() then return end
	K.window = K.window or buildWindow()
	WC.ShowPanel(K.window)
end

if WC.Tap then WC.Tap.fallback = function() Page.Toggle() end end

-- Blizzard's Settings, AddOns: one category with one button that opens the
-- page. Registered through Blizzard's addon API; nothing of theirs is opened
-- or changed by our code.
local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
	if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
	local canvas = CreateFrame("Frame")
	local made, open = pcall(CreateFrame, "Button", nil, canvas, "UIPanelButtonTemplate")
	if not made or not open then return end
	open:SetSize(260, 26)
	open:SetPoint("TOPLEFT", 16, -16)
	open:SetText("Open WoW Companion settings")
	open:SetScript("OnClick", function() Page.Toggle(true) end)
	WC.MarkFocusable(open)
	WC.Safely("the AddOns settings entry", function()
		Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(canvas, "WoW Companion"))
	end)
end)
