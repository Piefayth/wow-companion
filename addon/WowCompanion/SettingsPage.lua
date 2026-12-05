-- The settings page: one column of settings rows in our window, each row one
-- controller stop (Rows.lua: left and right change it, confirm opens a
-- dropdown's menu or presses a button, up and down move between rows). The
-- window's one page (below): each section's name a label over its rows, a row's
-- name at the left and its control at the edge, the focused row's note in the
-- page's one well at its foot.
-- Owned by Core so it works without the Agent; each addon adds its own rows.
-- Shown in a window of its own (the minimap mark, Blizzard's AddOns settings)
-- or inside another frame (the Companion window's Settings tab).
--
--   WC.SettingsPage.Add(row)     row: { kind = "dropdown" | "slider" | "button" | "key" | "fact",
--                                section (its label over its rows), label and text
--                                (its note; each a string or a function giving it), order (lower
--                                first; a section goes where its first row does),
--                                and by kind:
--                                options()/get()/set(name);
--                                min, max, steps, get()/set(value), format(value);
--                                button (its text, or a function giving it), onClick();
--                                key: as button, drawn as Blizzard's key-binding button;
--                                fact: value() the words in the control's place, nothing to
--                                change; read again every second while the page is shown }
--   WC.SettingsPage.Refresh()    the rows' values and notes drawn again, for rows
--                                whose values change by themselves
--   WC.SettingsPage.Open()       the page in its own window
--   WC.SettingsPage.Toggle()     that window opened, or closed when open
--   WC.SettingsPage.BindingRow(def)  a key row for a WoW binding: def = { action
--                                (the binding's name), section, order, label,
--                                what (its note) }; set by pressing (below)
--   WC.SettingsPage.ShowIn(f)    the page inside frame f (anchored to fill it)

local Page = {}
WC.SettingsPage = Page

local rows = {}    -- every row added: { row = the caller's table, frame = once made }
local refreshers = {} -- one per made row whose shown value can change
local facts = {}      -- one per made fact row: its name and value read again
local headers = {} -- section name -> its label
-- the controls 200 wide: Blizzard's 250 is for a 920-wide Settings window;
-- in ours it took half of each row and dwarfed the names
local ROW_H, CONTROL_W = 36, 200
-- a row's name in from the page's left; the control's inset from the right edge (a slider's value
-- text after it)
local LABEL_X, EDGE, VALUE_W = 12, 8, 32

local page = CreateFrame("Frame", "WowCompanionSettingsPage", UIParent)
page:Hide()

-- The window's one page (player/research/companion-unity-concepts.md, A): the rows on the page's
-- stone, each section's name a label over its rows (small gold capitals on a vine, never a stop), the
-- row under the cursor lit as every list's chosen row is (WC.Style.Lit); the focused row's note in the
-- page's one well at its foot, its name in gold. The note is fixed while the rows scroll.
local FOOT = 58
local LABEL_H, LABEL_GAP = 16, 14 -- a section's label, and the room over it
local BX, BY = WC.Style.BLEED_X, WC.Style.BLEED_Y
local band = CreateFrame("Frame", nil, page)
band:SetPoint("BOTTOMLEFT")
band:SetPoint("BOTTOMRIGHT")
band:SetHeight(FOOT)
WC.Style.PageRock(page)
local stone = WC.Style.Well(page, "claude", nil, false, { "Top" })
stone:SetPoint("TOPLEFT", -BX, BY)
stone:SetPoint("BOTTOMRIGHT", BX, -BY)
local note = WC.Style.Well(page, "you", WC.Style.DEEPER, false, { "Top" })
note:SetPoint("TOPLEFT", band, "TOPLEFT", -BX, 0)
note:SetPoint("BOTTOMRIGHT", band, "BOTTOMRIGHT", BX, -BY)
-- a setting's name and the note's title in LABEL
local LABEL = WC.Style.LABEL
local bandName = band:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
bandName:SetPoint("TOPLEFT", LABEL_X, -10)
bandName:SetPoint("RIGHT", -EDGE, 0)
bandName:SetJustifyH("LEFT")
bandName:SetTextColor(unpack(WC.Style.HEAD))
local bandText = band:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
bandText:SetPoint("TOPLEFT", bandName, "BOTTOMLEFT", 0, -4)
bandText:SetPoint("BOTTOMRIGHT", -EDGE, 2)
bandText:SetJustifyH("LEFT")
bandText:SetJustifyV("TOP")
-- a row's label or note: a string, or a function for one that changes
local function textOf(v)
	if type(v) == "function" then return v() end
	return v
end
-- with no row under the cursor, the well is empty: how to use the page is the legend's to say
local described
local function describe(row)
	described = row
	bandName:SetText(row and row.text and textOf(row.label) or "")
	bandText:SetText(row and row.text and textOf(row.text) or "")
end

-- the rows and their labels, in a scroll frame the controller's cursor scrolls as it moves
-- (SmartNavigation's HandleScroll); the scroll bar at its right (WC.ScrollBar)
local barWell = CreateFrame("Frame", nil, page)
barWell:SetPoint("TOPRIGHT", BX, BY)
barWell:SetPoint("BOTTOMRIGHT", band, "TOPRIGHT", BX, 0)
barWell:SetWidth(40)
local scroll = CreateFrame("ScrollFrame", nil, page)
-- its left edge out in the bleed: a row's cursor anchor (its LEFT, SetCursorAnchor) must lie strictly
-- inside the scroll frame, or SmartNavigation takes the row for scrolled out of view and never
-- reaches it (4171cfd put the rows on the scroll's edge: no row could be reached)
scroll:SetPoint("TOPLEFT", -BX, 0)
scroll:SetPoint("BOTTOMRIGHT", band, "TOPRIGHT", 0, 4)
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(1, 1)
scroll:SetScrollChild(content)
scroll:SetScript("OnSizeChanged", function(_, w) content:SetWidth(w) end)
scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(self, delta)
	local most = math.max(0, content:GetHeight() - self:GetHeight())
	self:SetVerticalScroll(math.min(most, math.max(0, self:GetVerticalScroll() - delta * ROW_H)))
end)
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

-- One setting: a row across the page, its name at the left
-- and its control at the edge; the row is the one stop, the cursor just left
-- of its name. While the cursor or the mouse is on it, the row is lit and its
-- control lights (r.OnRowLit, set by each kind and wrapped in makeRows; Rows.lua). The control
-- inside is out of the cycle, as in Blizzard's Settings.
local function settingRow(row, step, prompt)
	local r = CreateFrame("Button", nil, content)
	r:SetPoint("RIGHT", content, "RIGHT", -(12 + WC.ScrollBar.ROOM), 0)
	r:SetHeight(ROW_H)
	local fs = r:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	fs:SetPoint("LEFT", LABEL_X, 0)
	fs:SetPoint("RIGHT", r, "RIGHT", -(CONTROL_W + VALUE_W + EDGE + 12), 0)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	fs:SetTextColor(unpack(LABEL))
	local function name() fs:SetText(textOf(row.label)) end
	name()
	if type(row.label) == "function" then refreshers[#refreshers + 1] = name end
	r:SetScript("OnEnter", function() describe(row) end)
	r.OnRowFocus = function() describe(row) end
	WC.SetCursorAnchor(r, LABEL_X - 4)
	WC.RowStop(r, step, prompt)
	r.name = fs
	return r
end
-- the control against the right edge; a slider leaves room for its value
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
	dd:SetWidth(CONTROL_W + VALUE_W - 50)
	control:SetSize(CONTROL_W + VALUE_W, 26)
	place(r, control)
	control:SetAlpha(0)
	local face = CreateFrame("Frame", nil, r)
	face:SetSize(CONTROL_W + VALUE_W, 32)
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
		for _, name in ipairs(row.options()) do
			root:CreateRadio(name, function(n) return n == row.get() end, function(n) row.set(n) dd:SignalUpdate() end, name)
		end
	end)
	dd:RegisterCallback(DropdownButtonMixin.Event.OnUpdate, paint, face)
	refreshers[#refreshers + 1] = function() dd:GenerateMenu() paint() end
	control:SetSteppersShown(true)
	WC.MarkIgnored(control)
	WC.MarkIgnored(face)
	face:SetScript("OnShow", paint)
	paint()
	lightCaps(r, less, more)
	r:SetScript("OnClick", function() dd:MouseDown() dd:MouseUp() end)
	return r
end

-- A number in a range: the scroll bar on its side, the heartwood thumb riding
-- its groove, the value after it in bronze. Under it, invisible, Blizzard's
-- slider with steppers keeps the value; left and right step it as their
-- footer does (OnStepperClicked).
local function slider(row)
	local s
	local r = settingRow(row, function(dir) s:OnStepperClicked(dir > 0) end, "Adjust")
	s = CreateFrame("Frame", nil, r, "MinimalSliderWithSteppersTemplate")
	s:SetWidth(CONTROL_W)
	place(r, s, true)
	s:Init(row.get(), row.min, row.max, row.steps, {})
	s:SetAlpha(0)
	local face = CreateFrame("Frame", nil, r)
	face:SetSize(CONTROL_W, 32)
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
	value:SetPoint("LEFT", face, "RIGHT", 4, 0)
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
		row.set(v)
		paint(v)
	end, s)
	WC.MarkIgnored(s)
	WC.MarkIgnored(face)
	face:SetScript("OnShow", function() paint() end)
	paint()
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
	local function fill() b:SetLabel(textOf(row.button)) end
	fill()
	refreshers[#refreshers + 1] = fill
	b:SetScript("OnClick", row.onClick)
	r:SetScript("OnClick", row.onClick)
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
	refreshers[#refreshers + 1] = fill
	b:SetScript("OnClick", row.onClick)
	r:SetScript("OnClick", row.onClick)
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
	value:SetPoint("LEFT", r.name, "RIGHT", 12, 0)
	value:SetPoint("RIGHT", r, "RIGHT", -EDGE, 0)
	value:SetJustifyH("RIGHT")
	value:SetWordWrap(false)
	local function read()
		r.name:SetText(textOf(row.label))
		value:SetText(row.value() or "")
	end
	facts[#facts + 1] = read
	read()
	return r
end
local KINDS = { dropdown = dropdown, slider = slider, button = button, key = key, fact = fact }

-- a section's label over its first row: small gold capitals on a thin vine, never a stop
local function header(name)
	if headers[name] then return headers[name] end
	local h = CreateFrame("Frame", nil, content)
	h:SetHeight(LABEL_H)
	h.text = h:CreateFontString(nil, "OVERLAY", WC.Style.FONT.caps)
	h.text:SetPoint("LEFT")
	h.text:SetText(name)
	h.text:SetTextColor(unpack(WC.Style.LABEL))
	h.vine = CreateFrame("Frame", nil, h)
	h.vine:SetHeight(16)
	h.vine:SetPoint("LEFT", h.text, "RIGHT", 8, 0)
	h.vine:SetPoint("RIGHT")
	WC.Style.VineLine(h.vine, "Thin", false, true, true)
	headers[name] = h
	return h
end

-- Every row made once; the page laid out again whenever one is added:
-- sections in the order of their first row, rows in order within each, each
-- section under its label.
local function sectionOf(e) return e.row.section or "General" end
local function orderOf(e) return e.row.order or 50 end
-- the scroll bar above the drop shadow of whatever window shows the page (the Companion's page
-- well casts one from its top, its level + 20); set on each show, as the page is moved into another
-- frame, which resets levels set before
local function lift()
	local base = page:GetFrameLevel() + WC.Style.OVER_SHADE
	column:SetFrameLevel(base)
	for f, over in pairs(barLevels) do f:SetFrameLevel(base + over) end
end
local function makeRows()
	for _, e in ipairs(rows) do
		if not e.frame then
			local ok, made = pcall(KINDS[e.row.kind] or button, e.row)
			if ok then
				e.frame = made
				-- lit under the cursor as every list's chosen row is, its name gold
				local look, own = WC.Style.Lit(made), made.OnRowLit
				made.OnRowLit = function(on)
					look:Set(on)
					made.name:SetTextColor(unpack(on and WC.Style.NAME_LIT or LABEL))
					if own then own(on) end
				end
			else geterrorhandler()(("settings row %s: %s"):format(tostring(e.row.label), tostring(made))) end
		end
	end
end
local function layout()
	makeRows()
	local first = {}
	for _, e in ipairs(rows) do
		local s = sectionOf(e)
		first[s] = math.min(first[s] or math.huge, orderOf(e))
	end
	table.sort(rows, function(a, b)
		local sa, sb = sectionOf(a), sectionOf(b)
		if sa ~= sb then
			if first[sa] ~= first[sb] then return first[sa] < first[sb] end
			return sa < sb
		end
		return orderOf(a) < orderOf(b)
	end)
	local y, section = 4, nil
	for _, e in ipairs(rows) do
		if e.frame then
			local s = sectionOf(e)
			if s ~= section then
				if section then y = y + LABEL_GAP end
				local h = header(s)
				h:ClearAllPoints()
				h:SetPoint("TOPLEFT", content, "TOPLEFT", BX + LABEL_X, -y)
				h:SetPoint("RIGHT", content, "RIGHT", -(12 + WC.ScrollBar.ROOM), 0)
				y = y + LABEL_H + 2
				section = s
			end
			e.frame:SetPoint("TOPLEFT", BX, -y)
			y = y + ROW_H
		end
	end
	content:SetHeight(math.max(y, 1))
	lift()
end
-- the facts read fresh while the page is shown: at once, then every second
local function readFacts()
	for _, read in ipairs(facts) do WC.Safely("a settings fact", read) end
	if described and described.kind == "fact" then describe(described) end
end
local since = 0
page:SetScript("OnShow", function()
	layout()
	describe(nil)
	since = 0
	readFacts()
end)
page:SetScript("OnUpdate", function(_, elapsed)
	since = since + elapsed
	if since < 1 then return end
	since = 0
	readFacts()
end)

function Page.Add(row)
	rows[#rows + 1] = { row = row }
	if page:IsShown() then layout() end
end

function Page.Refresh()
	for _, refresh in ipairs(refreshers) do WC.Safely("a settings row's refresh", refresh) end
	if described then describe(described) end
end

-- frame is the page's area: its holder decides the margin (the Companion
-- window's pages already sit 12 px inside their well)
function Page.ShowIn(frame)
	page:SetParent(frame)
	page:ClearAllPoints()
	page:SetAllPoints()
	if not page:IsShown() then makeRows() end -- while hidden, where making frames costs the cursor nothing
	page:Show()
end

-- Its own window, a UI panel the controller's focus cycle reaches, in
-- Blizzard's panel art.
local window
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
	-- the light stone on the inset's floor, the page inside it, as in the
	-- Companion window's page well
	local inset = f.Inset or f
	local S = WC.Style
	local back = inset:CreateTexture(nil, "BACKGROUND", nil, 1)
	S.Stone(back, "claude")
	back:SetPoint("TOPLEFT", S.FLOOR, -S.FLOOR)
	back:SetPoint("BOTTOMRIGHT", -S.FLOOR, S.FLOOR)
	local well = CreateFrame("Frame", nil, inset)
	well:SetPoint("TOPLEFT", S.PAGE_X, -S.PAGE_Y)
	well:SetPoint("BOTTOMRIGHT", -S.PAGE_X, S.PAGE_Y)
	WC.MarkFocusable(f)
	if UIPanelWindows then
		UIPanelWindows["WowCompanionSettings"] = { area = "left", pushable = 1, whileDead = 1, allowOtherPanels = 1 }
	end
	f:SetScript("OnHide", function(self) WC.FrameHidden(self) end)
	f.well = well
	return f
end

function Page.Open()
	window = window or buildWindow()
	Page.ShowIn(window.well)
	WC.ShowPanel(window)
end
function Page.Toggle()
	if window and WC.PanelShown(window) then WC.HidePanel(window) else Page.Open() end
end

-- A row for one of our WoW bindings: press it, then the button. The press is
-- taken as Blizzard's key settings take one (KeybindListener: the button with
-- the modifiers held, CreateKeyChordStringUsingMetaKeyState; whatever the
-- button did before is unbound), and saved to the character's bindings. The
-- button it already has clears it, so the binding is off with no button. One
-- row listens at a time.
local BIND_SECONDS = 15
-- the game keeps these to itself: Focus UI and the game menu
local REFUSED = { PADBACK = true, PADFORWARD = true }
local listen = _G["WCBindingRowListen"] or CreateFrame("Frame", "WCBindingRowListen", UIParent)
listen:Hide()
-- the action listening and since when; each row's last word
local listening, listenedAt, notes = nil, nil, {}
local function stopListening()
	listening = nil
	listen:EnableGamePadButton(false)
	listen:SetScript("OnUpdate", nil)
	listen:Hide()
	Page.Refresh()
end
listen:SetScript("OnGamePadButtonDown", function(_, key)
	local action = listening
	if not action or IsKeyPressIgnoredForBinding(key) then return end
	if REFUSED[key] then
		notes[action] = ("%s is the game's own; press another."):format(WowCompanion_Glyph(key))
		Page.Refresh()
		return
	end
	if InCombatLockdown() then notes[action] = "Set it out of combat." stopListening() return end
	local chord = CreateKeyChordStringUsingMetaKeyState(key)
	local had = GetBindingKey(action)
	for _, old in ipairs({ GetBindingKey(action) }) do SetBinding(old) end
	if had == chord then
		notes[action] = "Cleared: it has no button."
	else
		local before = GetBindingAction(chord)
		SetBinding(chord, action)
		notes[action] = before ~= "" and ("It no longer does %s."):format(GetBindingName(before)) or nil
	end
	SaveBindings(GetCurrentBindingSet())
	stopListening()
end)
local function startListening(action)
	if InCombatLockdown() then notes[action] = "Set it out of combat." Page.Refresh() return end
	notes[action], listening, listenedAt = nil, action, GetTime()
	listen:Show()
	-- from the next frame, so the press that opened it is not taken
	listen:SetScript("OnUpdate", function()
		listen:EnableGamePadButton(true)
		if GetTime() - listenedAt > BIND_SECONDS then stopListening() end
	end)
	Page.Refresh()
end
function Page.BindingRow(def)
	local action = def.action
	Page.Add({
		kind = "key", section = def.section, order = def.order, label = def.label,
		text = function()
			return notes[action] or (def.what .. " Press the row, then the button; its own button again clears it.")
		end,
		button = function()
			if listening == action then return "Press a button" end
			local key = GetBindingKey(action)
			if not key then return "Not set" end
			local glyphs = {}
			for part in key:gmatch("[^-]+") do glyphs[#glyphs + 1] = WowCompanion_Glyph(part) end
			return table.concat(glyphs, " + ")
		end,
		onClick = function() if listening == action then stopListening() else startListening(action) end end,
	})
end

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
	open:SetScript("OnClick", Page.Open)
	WC.MarkFocusable(open)
	WC.Safely("the AddOns settings entry", function()
		Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(canvas, "WoW Companion"))
	end)
end)

