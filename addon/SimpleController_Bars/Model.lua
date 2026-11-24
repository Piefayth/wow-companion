-- The rules, with no game API: which chords there are, where each keeps its spells,
-- which chord a press belongs to, and the secure snippet that decides it in play.
-- Tested by tools/test_simplecontroller.py, every combination.
local _, CB = ...

CB.ACTIVE_LEVEL = 5 -- the frame level Blizzard raises the active gamepad bar to

-- Where a row keeps its eight spells: the first eight slots of one of Blizzard's
-- keyboard action bars 2-8, which a controller player never sees, or one bar of a
-- controller page (whose d-pad paging then shows them).
CB.SOURCES = {
	{ id = "bar2", name = "Action Bar 2", first = 61 },
	{ id = "bar3", name = "Action Bar 3", first = 49 },
	{ id = "bar4", name = "Action Bar 4", first = 25 },
	{ id = "bar5", name = "Action Bar 5", first = 37 },
	{ id = "bar6", name = "Action Bar 6", first = 145 },
	{ id = "bar7", name = "Action Bar 7", first = 157 },
	{ id = "bar8", name = "Action Bar 8", first = 169 },
	{ id = "page2left", name = "Controller page 2, left", first = 213, page = true },
	{ id = "page2right", name = "Controller page 2, right", first = 221, page = true },
	{ id = "page2bottom", name = "Controller page 2, bottom", first = 229, page = true },
	{ id = "page3left", name = "Controller page 3, left", first = 241, page = true },
	{ id = "page3right", name = "Controller page 3, right", first = 249, page = true },
	{ id = "page3bottom", name = "Controller page 3, bottom", first = 257, page = true },
}
local SOURCE = {}
for _, source in ipairs(CB.SOURCES) do SOURCE[source.id] = source end
CB.SOURCE = SOURCE

-- The six chords the game lets us tell apart (docs/proposals/native-chords.md): a
-- shoulder, which shows its targeting bar, with L2, R2 or both, which light one bar
-- of Blizzard's (`lit`). `replaces`: what the chord did without this addon.
CB.CHORDS = {
	{ setting = "left", shoulder = "L", on = true, source = "bar2", lit = { "leftBar" },
		keys = { "PADLSHOULDER", "PADLTRIGGER" }, flyout = "LeftClassAction", replaces = "your class or pet flyout" },
	{ setting = "leftCross", shoulder = "L", on = false, source = "bar3", lit = { "rightBar", "stanceBar" },
		keys = { "PADLSHOULDER", "PADRTRIGGER" }, replaces = "the R2 bar" },
	{ setting = "leftBoth", shoulder = "L", on = false, source = "bar4", lit = { "bottomBar" },
		keys = { "PADLSHOULDER", "PADLTRIGGER", "PADRTRIGGER" }, replaces = "the L2 + R2 bar" },
	{ setting = "right", shoulder = "R", on = true, source = "bar5", lit = { "rightBar", "stanceBar" },
		keys = { "PADRSHOULDER", "PADRTRIGGER" }, flyout = "RightClassAction", replaces = "your class or pet flyout" },
	{ setting = "rightCross", shoulder = "R", on = false, source = "bar6", lit = { "leftBar" },
		keys = { "PADRSHOULDER", "PADLTRIGGER" }, replaces = "the L2 bar" },
	{ setting = "rightBoth", shoulder = "R", on = false, source = "bar7", lit = { "bottomBar" },
		keys = { "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER" }, replaces = "the L2 + R2 bar" },
}
CB.EXTRAS = { setting = "extras", source = "bar8" }

-- Every row that keeps spells: the six chords and the extra buttons.
function CB.Rows()
	local rows = {}
	for _, chord in ipairs(CB.CHORDS) do rows[#rows + 1] = chord end
	rows[#rows + 1] = CB.EXTRAS
	return rows
end

local function slotsKey(row) return row.setting .. "Slots" end
CB.SlotsKey = slotsKey

local function enabled(db, row)
	if row == CB.EXTRAS then return true end
	local on = db[row.setting]
	if on == nil then return row.on end
	return on
end
CB.Enabled = enabled

-- Each enabled row's source; a row whose source is unknown or already taken by an
-- earlier row keeps nothing and is named in `clashes`.
function CB.Layout(db)
	local placed, taken, clashes = {}, {}, {}
	for _, row in ipairs(CB.Rows()) do
		if enabled(db, row) then
			local id = db[slotsKey(row)] or row.source
			if SOURCE[id] and not taken[id] then
				taken[id] = row
				placed[row] = SOURCE[id]
			else
				clashes[#clashes + 1] = row
			end
		end
	end
	return placed, clashes
end

-- The sources a row may pick: its own, and every one no other enabled row holds.
function CB.Choices(db, row)
	local held = {}
	for _, other in ipairs(CB.Rows()) do
		if other ~= row and enabled(db, other) then held[db[slotsKey(other)] or other.source] = true end
	end
	local out = {}
	for _, source in ipairs(CB.SOURCES) do
		if not held[source.id] then out[#out + 1] = source end
	end
	return out
end

-- Which of `chords` (one shoulder's, in order) a press belongs to, from what the
-- game shows: whether that shoulder's targeting bar is up, and each bar's level.
function CB.ChordFor(chords, shown, level)
	if not shown then return nil end
	for n, chord in ipairs(chords) do
		for _, key in ipairs(chord.lit) do
			if level(key) == CB.ACTIVE_LEVEL then return chord, n end
		end
	end
end

-- The secure snippet on key `i`'s button for a shoulder with `count` chords
-- (OnClick, wrapped: self, button, down). Down: the first chord whose bar is lit
-- (refs a<n>, b<n>) presses its look (watch<n>) and casts its slot, or its macro's
-- text; none: the targeting bar's own button (cb-pass). Up: the chord pressed lets
-- its look go, and the click stops there.
function CB.FireSnippet(i, count)
	return ([[
		if not down then
			local held = self:GetAttribute("cb-held")
			if held then self:GetFrameRef("watch" .. held):RunAttribute("cb-release", %d) end
			self:SetAttribute("cb-held", nil)
			return false
		end
		local text = self:GetAttribute("cb-pass")
		for n = 1, %d do
			local a, b = self:GetFrameRef("a" .. n), self:GetFrameRef("b" .. n)
			if a:GetFrameLevel() == %d or (b and b:GetFrameLevel() == %d) then
				self:GetFrameRef("watch" .. n):RunAttribute("cb-press", %d)
				self:SetAttribute("cb-held", n)
				local macro = GetActionInfo(self:GetAttribute("cb-slot" .. n)) == "macro" and self:GetAttribute("cb-macro" .. n)
				text = macro or self:GetAttribute("cb-chord" .. n)
				break
			end
		end
		self:SetAttribute("macrotext", text)
	]]):format(i, count, CB.ACTIVE_LEVEL, CB.ACTIVE_LEVEL, i)
end
