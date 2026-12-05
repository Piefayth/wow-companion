-- Simple Controller: Bars, a standalone addon of the suite: up to ten chord bars
-- (Bars.lua) and eight extra buttons (Extras.lua), each keeping its spells on slots
-- chosen for it once and kept, per character. It requires the suite's core,
-- SimpleController, whose editor edits its bars; its settings are its own pages in
-- Options > AddOns (Settings.lua). Saved: SimpleControllerBarsDB, per character. Its
-- public API is SimpleControllerBars (API.lua). In game, tools/sc_bars_test.py adds a
-- guided test run: a panel says what to press, and each step checks the real slots.
--
-- The rules, with no game API: which chords there are, where each keeps its spells,
-- and the secure snippet that picks a press's chord in play. Tested by
-- tools/test_simplecontroller.py, every combination (the secure snippets themselves
-- need the game).
local _, CB = ...

-- Where a row keeps its eight spells, best first: the first eight slots of one of
-- Blizzard's keyboard action bars 2-8, which a controller player never sees, and
-- last a bar of a controller page, which its d-pad paging shows.
CB.SOURCES = {
	{ id = "bar2", name = "Action Bar 2", first = 61 },
	{ id = "bar3", name = "Action Bar 3", first = 49 },
	{ id = "bar4", name = "Action Bar 4", first = 25 },
	{ id = "bar5", name = "Action Bar 5", first = 37 },
	{ id = "bar6", name = "Action Bar 6", first = 145 },
	{ id = "bar7", name = "Action Bar 7", first = 157 },
	{ id = "bar8", name = "Action Bar 8", first = 169 },
	{ id = "page2left", name = "controller page 2's left bar", first = 213, page = true },
	{ id = "page2right", name = "controller page 2's right bar", first = 221, page = true },
	{ id = "page2bottom", name = "controller page 2's bottom bar", first = 229, page = true },
	{ id = "page3left", name = "controller page 3's left bar", first = 241, page = true },
	{ id = "page3right", name = "controller page 3's right bar", first = 249, page = true },
	{ id = "page3bottom", name = "controller page 3's bottom bar", first = 257, page = true },
}
local SOURCE = {}
for _, source in ipairs(CB.SOURCES) do SOURCE[source.id] = source end

-- The bars: each on a chord the player sets by holding it (docs/proposals/pressed-chords.md),
-- saved as its buttons in the order they were held, joined by ">" (db[setting]; none:
-- off), with its order (db[setting .. "Order"], Keys.lua: "any", "only", "together");
-- `keys` and `order` are read from them at login. A chord is two or more of the
-- shoulders, triggers and starters (any button but the bars' own eight, the reserved and
-- the stick directions), or one starter: a shoulder or trigger alone is Blizzard's.
-- Never in a chord: what a controller reaches the menus with, in Blizzard's own legend
-- of what each button does in play (Blizzard_Gamepad's GamepadPersistentInputLegend.lua).
CB.RESERVED = { PADBACK = "Focus UI", PADFORWARD = "the game menu" }
-- a stick pushed, which the game also reports as buttons (GamePadStickAxisButtons)
local STICK_DIRECTIONS = { "PADLSTICKUP", "PADLSTICKDOWN", "PADLSTICKLEFT", "PADLSTICKRIGHT",
	"PADRSTICKUP", "PADRSTICKDOWN", "PADRSTICKLEFT", "PADRSTICKRIGHT" }
CB.ORDERS = { "any", "only", "together" }
CB.BARS = {}
for n = 1, 10 do CB.BARS[n] = { setting = "bar" .. n, name = "Bar " .. n } end
CB.EXTRAS = { setting = "extras" }

-- Every row that keeps spells: the bars, then the extra buttons.
function CB.Rows()
	local rows = {}
	for _, row in ipairs(CB.BARS) do rows[#rows + 1] = row end
	rows[#rows + 1] = CB.EXTRAS
	return rows
end

local function has(list, key)
	for _, each in ipairs(list) do
		if each == key then return true end
	end
	return false
end

function CB.IsStarterKey(key)
	return not (has(SimpleController.KEYS, key) or has(SimpleController.CHORD_KEYS, key)
		or CB.RESERVED[key] or has(STICK_DIRECTIONS, key))
end

-- A chord saved and read back: its buttons in the order held.
function CB.ChordText(keys) return table.concat(keys, ">") end
function CB.ChordKeys(text)
	local keys = {}
	for key in (text or ""):gmatch("[^>]+") do keys[#keys + 1] = key end
	return keys
end

local function sameSet(a, b)
	if #a ~= #b then return false end
	for _, key in ipairs(a) do
		if not has(b, key) then return false end
	end
	return true
end

-- Whether two presses next to each other in `keys`' order are both silent read by
-- `mode` (Keys.lua's Step), so nothing tells which came first: why, or nil.
function CB.Untold(keys, mode)
	local trigger, last
	for _, key in ipairs(keys) do
		local kind = SimpleController.KIND[key]
		local silent = SimpleController.Silent(kind, trigger, mode)
		if silent and last then
			return ("with %s, %s and then %s make no sign of their order"):format(
				mode == "c" and "Compact on" or "Show Input Prompts off", GetBindingText(last), GetBindingText(key))
		end
		last = silent and key or nil
		trigger = trigger or kind == "t"
	end
end

-- Why `keys` (in the order held), in `order`, cannot be `row`'s chord (one of `rows`,
-- each with its keys and order), read by `mode`; or nil.
function CB.ChordProblem(keys, order, row, rows, mode)
	local starter = false
	for _, key in ipairs(keys) do
		if has(SimpleController.KEYS, key) then return "The d-pad and face buttons are the bar's own buttons." end
		if CB.RESERVED[key] then
			return GetBindingText(key) .. " is " .. CB.RESERVED[key] .. ": it cannot be part of a chord."
		elseif has(STICK_DIRECTIONS, key) then
			return "A stick pushed cannot be part of a chord."
		elseif CB.IsStarterKey(key) then
			starter = true
		end
	end
	if #keys == 1 and not starter then return "Add another button: " .. GetBindingText(keys[1]) .. " alone is Blizzard's own bar." end
	if #keys > 3 then return "A chord is at most three buttons." end
	if order ~= "any" then
		local untold = CB.Untold(keys, mode)
		if untold then return "In this order it cannot be told: " .. untold .. "." end
	end
	for _, other in ipairs(rows) do
		if other ~= row and other.keys and sameSet(other.keys, keys) then
			if order == "any" or other.order == "any" then
				return other.name .. " has those buttons" .. (other.order == "any" and " in any order." or ".")
			end
			if CB.ChordText(other.keys) == CB.ChordText(keys) then return other.name .. " has that order." end
			if order == "together" and other.order == "together" then
				return other.name .. " takes those buttons pressed together."
			end
		end
	end
end

-- Blizzard's class button a chord opens (L1 + L2, R1 + R2, in any order), which it takes
-- over: its flyout opens from its own OnUpdate while the buttons are held, whatever bar
-- they pick (Settings.lua says what it is by class).
local FLYOUTS = { LeftClassAction = { "PADLSHOULDER", "PADLTRIGGER" }, RightClassAction = { "PADRSHOULDER", "PADRTRIGGER" } }
function CB.Flyout(keys)
	for flyout, chord in pairs(FLYOUTS) do
		if sameSet(chord, keys) then return flyout end
	end
end

-- The shoulder a bar sits beside: the one it has, alone of the two.
function CB.Side(keys)
	local left, right = has(keys, "PADLSHOULDER"), has(keys, "PADRSHOULDER")
	if left ~= right then return left and "L" or "R" end
end

local function slotsKey(row) return row.setting .. "Slots" end
CB.SlotsKey = slotsKey

-- Every row is off until the player sets it, per character: a character with nothing
-- saved has Blizzard's controls as they are.
local function enabled(db, row)
	if row == CB.EXTRAS then return db[row.setting] == true end
	return type(db[row.setting]) == "string" and db[row.setting] ~= ""
end
CB.Enabled = enabled

-- Each enabled row's source. A row keeps the one it was given (db[<row>Slots]), on
-- or off, so its spells never move; one without takes the least bad free source:
-- an empty keyboard bar, a keyboard bar holding spells, an empty controller page
-- bar, a page bar holding spells. `isEmpty(source)` asks the game. Returns the
-- placed rows' sources and the rows just given a controller page, to say so.
function CB.Layout(db, isEmpty)
	local rows, taken, placed, paged = CB.Rows(), {}, {}, {}
	for _, row in ipairs(rows) do
		local id = db[slotsKey(row)]
		if SOURCE[id] and not taken[id] then taken[id] = row else db[slotsKey(row)] = nil end
	end
	for _, row in ipairs(rows) do
		if enabled(db, row) then
			if not db[slotsKey(row)] then
				local best
				for _, want in ipairs({ { false, true }, { false, false }, { true, true }, { true, false } }) do
					for _, source in ipairs(CB.SOURCES) do
						if not best and not taken[source.id] and (source.page or false) == want[1] and isEmpty(source) == want[2] then
							best = source
						end
					end
				end
				db[slotsKey(row)] = best.id
				taken[best.id] = row
				if best.page then paged[#paged + 1] = row end
			end
			placed[row] = SOURCE[db[slotsKey(row)]]
		end
	end
	return placed, paged
end

CB.ACTIVE_LEVEL = 5 -- the frame level Blizzard raises its active bar to (ActionBar.lua)

-- The keys' keeper (cb-hear, run by it, returning the sequence and the buttons held): it
-- reads the buttons the bars are told apart by (cb-kinds, Keys.lua's: a starter from
-- its own button's cb-held<k>, a shoulder or trigger from the pad's state at
-- cb-index<k>, a shoulder also from its targeting bar showing, ref shows<k>, which comes
-- before the pad's state catches up), steps the sequence (cb-seq) by the mode
-- (cb-mode), and has the eight keys while what is held is part of a bar's buttons or a
-- starter is held (cb-starter). Run as anything secure code is told of changes (a
-- Blizzard bar or its prompts shown or hidden, a starter, a press).
CB.HEAR = [[
	local kinds, state = self:GetAttribute("cb-kinds"), GetGamePadState()
	local held, starter = "", false
	for k = 1, strlen(kinds) do
		local kind, down = strsub(kinds, k, k), false
		if kind == "o" then
			down = self:GetAttribute("cb-held" .. k) and true or false
			starter = starter or down
		else
			down = (state and state.buttons[self:GetAttribute("cb-index" .. k)]) and true or false
			if not down and kind == "s" then down = self:GetFrameRef("shows" .. k):IsShown() and true or false end
		end
		held = held .. (down and "1" or "0")
	end
	local seq = self:RunAttribute("cb-step", self:GetAttribute("cb-seq"), held, kinds, self:GetAttribute("cb-mode"))
	self:SetAttribute("cb-seq", seq)
	self:SetAttribute("cb-starter", starter)
	local bound = starter
	if not bound and strfind(held, "1", 1, true) then
		for n = 1, self:GetAttribute("cb-count") do
			local want, part = self:GetAttribute("cb-want" .. n), true
			for k = 1, strlen(held) do
				if strsub(held, k, k) == "1" and strsub(want, k, k) ~= "1" then part = false end
			end
			bound = bound or part
		end
	end
	if bound ~= (self:GetAttribute("cb-bound") or false) then
		self:SetAttribute("cb-bound", bound)
		self:RunAttribute(bound and "cb-bind" or "cb-free")
	end
	return seq, held
]]

-- The secure snippet on key `i`'s button (OnClick, wrapped: self, button, down). Down:
-- the keeper (ref keys) hears, and the bar the sequence picks (Keys.lua's Pick) presses
-- its look (watch<n>) and casts its slot, or its macro's text. None: with a starter
-- held, nothing; else Blizzard's own press, of the button pass<b> of whichever of its
-- `bars` (bar<b>) is active, with the text of the macro in its slot (which that press
-- does not run). Up: the bar pressed lets its look go; Blizzard's button pressed is
-- released (run on this edge), so it shows pressed while held, as its own press does.
function CB.FireSnippet(i, bars)
	return ([[
		if not down then
			local held = self:GetAttribute("cb-held")
			if held then self:GetFrameRef("watch" .. held):RunAttribute("cb-release", %d) end
			self:SetAttribute("cb-held", nil)
			-- a slot given a tap and a hold (API.lua): its line for a tap (the timer still
			-- shown) or a hold, cast on this edge
			local tapping = self:GetAttribute("cb-tapping")
			if tapping then
				self:SetAttribute("cb-tapping", nil)
				local tap = self:GetFrameRef("tap")
				local quick = tap:IsShown()
				tap:UnregisterAutoHide()
				tap:Hide()
				self:SetAttribute("useOnKeyDown", false)
				self:SetAttribute("macrotext", self:GetAttribute((quick and "cb-xtap" or "cb-xhold") .. tapping) or "")
				return
			end
			local passed = self:GetAttribute("cb-passed")
			self:SetAttribute("cb-passed", nil)
			if not passed then return false end
			-- the release of Blizzard's button pressed, run on this edge
			self:SetAttribute("useOnKeyDown", false)
			self:SetAttribute("macrotext", "/click " .. self:GetFrameRef("pass" .. passed):GetName() .. " LeftButton")
			return
		end
		self:SetAttribute("useOnKeyDown", true)
		local keys = self:GetFrameRef("keys")
		local seq, held = keys:RunAttribute("cb-hear")
		local n = keys:RunAttribute("cb-pick", seq, held)
		if n then
			self:GetFrameRef("watch" .. n):RunAttribute("cb-press", %d)
			self:SetAttribute("cb-held", n)
			if self:GetAttribute("cb-xon" .. n) then
				-- its down line now; tap or hold is known at the release, by a timer that
				-- hides itself after the tap's time
				local tap = self:GetFrameRef("tap")
				tap:Show()
				tap:RegisterAutoHide(self:GetAttribute("cb-xtime" .. n))
				self:SetAttribute("cb-tapping", n)
				self:SetAttribute("macrotext", self:GetAttribute("cb-xdown" .. n) or "")
				return
			end
			local macro = GetActionInfo(self:GetAttribute("cb-slot" .. n)) == "macro" and self:GetAttribute("cb-macro" .. n)
			self:SetAttribute("macrotext", macro or self:GetAttribute("cb-chord" .. n))
			return
		end
		local text = ""
		if not keys:GetAttribute("cb-starter") then
			for b = 1, %d do
				local bar = self:GetFrameRef("bar" .. b)
				if bar:IsVisible() and bar:GetFrameLevel() == %d then
					-- a group cursor (API.lua SetGroupCursor) takes the d-pad on L1's friendly
					-- bar: its line, after spending L1's tab-target; nothing passed, so the up
					-- edge does nothing
					if %d <= 4 and b == self:GetAttribute("cb-friendly") then
						local group = keys:GetFrameRef("group")
						local line = group and group:RunAttribute("sc-move", %d)
						if line then
							text = self:GetAttribute("cb-consume") .. "\n" .. line
							break
						end
					end
					local pass = self:GetFrameRef("pass" .. b)
					local slot = pass:GetID()
					text = "/click " .. pass:GetName() .. " LeftButton 1"
					if GetActionInfo(slot) == "macro" then text = text .. "\n" .. (self:GetAttribute("cb-slotmacro" .. slot) or "") end
					self:SetAttribute("cb-passed", b)
					break
				end
			end
		end
		self:SetAttribute("macrotext", text)
	]]):format(i, i, bars, CB.ACTIVE_LEVEL, i, i)
end
