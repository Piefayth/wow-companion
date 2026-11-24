-- An in-game test run for Simple Controller: Bars, installed into the addon for a test
-- session only (python -I tools/sc_bars_test.py install|remove). A panel at the top of
-- the screen says one thing to do; each step waits until the player has done it, then
-- checks the real state (the slots, not the picture) against what must hold, and shows
-- PASS or FAIL. SCBarsTest.Report() gives everything, read by the companion's strip.
local _, CB = ...

local T = { results = {} }
SCBarsTest = T

local panel = CreateFrame("Frame", nil, UIParent)
panel:SetFrameStrata("TOOLTIP")
panel:SetSize(1000, 90)
panel:SetPoint("TOP", 0, -40)
local back = panel:CreateTexture(nil, "BACKGROUND")
back:SetAllPoints()
back:SetColorTexture(0, 0, 0, 0.75)
local say = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
say:SetPoint("TOP", 0, -12)
local last = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
last:SetPoint("TOP", say, "BOTTOM", 0, -10)
panel:Hide()

local function record(ok, what, detail)
	local line = ("%s %s%s"):format(ok and "PASS" or "FAIL", what, detail and (" | " .. detail) or "")
	T.results[#T.results + 1] = line
	last:SetText(line)
	last:SetTextColor(ok and 0.3 or 1, ok and 1 or 0.3, 0.3)
end

local function slotText(slot)
	local kind, id = GetActionInfo(slot)
	return kind and (kind:sub(1, 1) .. tostring(id)) or "-"
end

local function row(first)
	local out = {}
	for i = 1, 8 do out[i] = slotText(first + i - 1) end
	return out
end

local function same(a, b)
	for i = 1, 8 do
		if a[i] ~= b[i] then return false end
	end
	return true
end

local function show(list) return table.concat(list, " ") end

local editor = GamepadActionBarEditFrame
local function editBars() return editor.PageUnit.actionBars end
local function barSlots(key)
	local out = {}
	for i, button in ipairs(editBars()[key].actionButtons) do out[i] = button.action or button:GetAttribute("action") end
	return out
end
local function barRow(key)
	local out = {}
	for i, slot in ipairs(barSlots(key)) do out[i] = slotText(slot) end
	return out
end
local function activeKey()
	for _, key in ipairs(CB.LIT_BARS) do
		if editBars()[key] == editor.PageUnit.activeBar then return key end
	end
	return "none"
end

-- what one of our enlarged bars shows (prefix "SimpleControllerBarsBind" in the
-- editor, "SimpleControllerBars" in play): the picture over a button while traded,
-- else its own icon
local function shownOf(button)
	local texture
	for _, region in ipairs({ button:GetRegions() }) do
		local layer, sub = region:GetDrawLayer()
		if region:IsObjectType("Texture") and layer == "ARTWORK" and sub == 7 and region:IsShown() and region:GetTexture() then
			texture = region:GetTexture()
		end
	end
	if not texture and button.icon:GetAlpha() > 0 and button.icon:IsShown() then texture = button.icon:GetTexture() end
	return tostring(texture or "-")
end
local function shownRow(chord, prefix)
	local bar = _G[(prefix or "SimpleControllerBarsBind") .. chord.setting]
	local out = {}
	for i, button in ipairs(bar.actionButtons) do out[i] = shownOf(button) end
	return out
end
local function textures(list)
	local out = {}
	for i, slot in ipairs(list) do out[i] = tostring(HasAction(slot) and GetActionTexture(slot) or "-") end
	return out
end

local function keysExactly(keys)
	local want = {}
	for _, key in ipairs(keys) do want[key] = true end
	for _, key in ipairs(CB.CHORD_KEYS) do
		if (want[key] or false) ~= (IsKeyDown(key) and true or false) then return false end
	end
	return true
end

-- the steps, built when the run starts from the chords switched on
local steps, current, settle = {}, 0, 0
local function bindSteps(chord, first)
	local name = CB.RowName(chord)
	local before, beforeTarget, key, beforeAll
	local pick = 1 -- the button to bind on: an empty one, so the bind always changes it
	steps[#steps + 1] = {
		say = "Let go of everything, then open the bind screen with any spell (spellbook > a spell > bind)",
		ready = function() return editor:IsShown() and editor.activeMode == "BIND_ACTION" and not IsKeyDown("PADLSHOULDER") and not IsKeyDown("PADRSHOULDER") end,
		check = function()
			before = row(first)
			pick = 1
			for i = 8, 1, -1 do
				if before[i] == "-" then pick = i end
			end
			beforeAll = {}
			for slot = 181, 272 do beforeAll[slot] = slotText(slot) end
			for slot = 1, 12 do beforeAll[slot] = slotText(slot) end
		end,
	}
	steps[#steps + 1] = {
		say = ("Hold %s (any order) and keep holding"):format(name),
		ready = function() return keysExactly(chord.keys) end,
		settle = 20,
		check = function()
			key = activeKey()
			if key == "none" then return record(false, name .. ": Blizzard's active bar is not a trigger bar") end
			local theirs = barSlots(key)
			beforeTarget = {}
			for i, slot in ipairs(theirs) do beforeTarget[i] = beforeAll[slot] end
			local traded = same(barRow(key), before) and same(row(first), beforeTarget)
			record(traded, name .. ": traded with Blizzard's " .. key,
				("ours %s | %s %s | ours before %s | %s before %s"):format(show(row(first)), key, show(barRow(key)), show(before), key, show(beforeTarget)))
			local wantShown = textures(theirs)
			local shown = shownRow(chord)
			record(same(shown, wantShown), name .. ": our bar shows our spells",
				("shown %s | wanted %s"):format(show(shown), show(wantShown)))
		end,
	}
	steps[#steps + 1] = {
		say = function() return ("Still holding %s, press %s"):format(name, GetBindingText(CB.KEYS[pick])) end,
		ready = function() return not editor:IsShown() and not IsKeyDown("PADLSHOULDER") and not IsKeyDown("PADRSHOULDER") and not IsKeyDown("PADLTRIGGER") and not IsKeyDown("PADRTRIGGER") end,
		settle = 20,
		check = function()
			local now = row(first)
			local ok = now[pick] ~= "-" and now[pick] ~= before[pick]
			for i = 1, 8 do
				if i ~= pick and now[i] ~= before[i] then ok = false end
			end
			record(ok, ("%s: bound on button %d, the rest unchanged"):format(name, pick), ("ours %s | before %s"):format(show(now), show(before)))
			local moved = {}
			for slot, was in pairs(beforeAll) do
				if slotText(slot) ~= was then moved[#moved + 1] = slot .. ":" .. was .. ">" .. slotText(slot) end
			end
			table.sort(moved)
			record(#moved == 0, name .. ": Blizzard's bars unchanged", #moved > 0 and table.concat(moved, " ") or nil)
		end,
	}
end

local function noKeys()
	for _, key in ipairs(CB.CHORD_KEYS) do
		if IsKeyDown(key) then return false end
	end
	return true
end
local function snapshot()
	local all = {}
	for slot = 181, 272 do all[slot] = slotText(slot) end
	for slot = 1, 12 do all[slot] = slotText(slot) end
	return all
end
local function blizzardUnchanged(name, beforeAll)
	local moved = {}
	for slot, was in pairs(beforeAll) do
		if slotText(slot) ~= was then moved[#moved + 1] = slot .. ":" .. was .. ">" .. slotText(slot) end
	end
	table.sort(moved)
	record(#moved == 0, name .. ": Blizzard's bars unchanged", #moved > 0 and table.concat(moved, " ") or nil)
end
local function keyName(i) return GetBindingText(CB.KEYS[i]) end

-- Edit Action Bar: pick up a spell of ours, put it on another of our buttons, then pick
-- it up again, let go of the chord and cancel: it must come back
local function editSteps(chord, first)
	local name = CB.RowName(chord)
	local before, beforeAll, theirs, a, b, skip
	local function ready(fn) return function() return skip or fn() end end
	steps[#steps + 1] = {
		say = "Let go of everything; open the bind screen with any spell, then Edit Action Bar (triangle)",
		ready = function() return editor:IsShown() and editor.activeMode == "SELECT_ACTION_TO_PICKUP" and noKeys() end,
		settle = 10,
		check = function()
			before, beforeAll, skip, a, b = row(first), snapshot(), false, nil, nil
			for i = 8, 1, -1 do
				if before[i] ~= "-" then a = i end
			end
			for i = 8, 1, -1 do
				if before[i] == "-" then b = i end
			end
			if not (a and b) then
				skip = true
				record(false, name .. ": needs a filled and an empty button to test moving", show(before))
			end
		end,
	}
	steps[#steps + 1] = {
		say = function() return skip and "(skipped)" or ("Hold %s and keep holding"):format(name) end,
		ready = ready(function() return keysExactly(chord.keys) end),
		settle = 20,
		check = function()
			if skip then return end
			local key = activeKey()
			if key == "none" then
				skip = true
				return record(false, name .. ": Blizzard's active bar is not a trigger bar")
			end
			theirs = barSlots(key)
			record(same(barRow(key), before), name .. ": traded into Blizzard's " .. key, show(barRow(key)))
			record(same(shownRow(chord), textures(theirs)), name .. ": our bar shows our spells",
				("shown %s | wanted %s"):format(show(shownRow(chord)), show(textures(theirs))))
		end,
	}
	steps[#steps + 1] = {
		say = function() return skip and "(skipped)" or ("Still holding, press %s to pick it up"):format(keyName(a)) end,
		ready = ready(function() return editor.activeMode == "PLACE_OR_CLEAR_HELD_ACTION" end),
		settle = 10,
		check = function()
			if skip then return end
			record(editor.pickupSlot == theirs[a] and slotText(theirs[a]) == "-", ("%s: picked up from button %d"):format(name, a),
				("pickupSlot %s, wanted %s; it holds %s"):format(tostring(editor.pickupSlot), tostring(theirs[a]), slotText(theirs[a])))
		end,
	}
	steps[#steps + 1] = {
		say = function() return skip and "(skipped)" or ("Still holding, press %s to put it down"):format(keyName(b)) end,
		ready = ready(function() return editor.activeMode == "SELECT_ACTION_TO_PICKUP" end),
		settle = 10,
		check = function()
			if skip then return end
			record(slotText(theirs[b]) == before[a], ("%s: put down on button %d"):format(name, b),
				("it holds %s, wanted %s"):format(slotText(theirs[b]), before[a]))
		end,
	}
	steps[#steps + 1] = {
		say = function() return skip and "(skipped)" or "Let go of everything" end,
		ready = ready(function() return noKeys() and editor.activeMode == "SELECT_ACTION_TO_PICKUP" end),
		settle = 20,
		check = function()
			if skip then return end
			local now, want = row(first), {}
			for i = 1, 8 do want[i] = before[i] end
			want[a], want[b] = "-", before[a]
			record(same(now, want), ("%s: moved from button %d to %d on our bar"):format(name, a, b),
				("ours %s | wanted %s"):format(show(now), show(want)))
			blizzardUnchanged(name, beforeAll)
		end,
	}
	steps[#steps + 1] = {
		say = function()
			return skip and "(skipped)" or ("Hold %s, press %s to pick it up, then let go of the chord"):format(name, keyName(b))
		end,
		ready = ready(function() return editor.activeMode == "PLACE_OR_CLEAR_HELD_ACTION" and noKeys() end),
		settle = 20,
		check = function()
			if skip then return end
			record(editor.pickupSlot == theirs[b] and slotText(theirs[b]) == "-", name .. ": still traded while the editor holds it",
				("pickupSlot %s, wanted %s"):format(tostring(editor.pickupSlot), tostring(theirs[b])))
		end,
	}
	steps[#steps + 1] = {
		say = function() return skip and "(skipped)" or "Press circle to cancel" end,
		ready = ready(function() return editor.activeMode == "SELECT_ACTION_TO_PICKUP" and noKeys() end),
		settle = 20,
		check = function()
			if skip then return end
			local now = row(first)
			record(now[b] == before[a] and now[a] == "-", name .. ": cancel put it back on our bar", ("ours %s"):format(show(now)))
			blizzardUnchanged(name, beforeAll)
		end,
	}
	-- the same button between our bar and the Blizzard bar it trades with, both ways: the
	-- two spells swap places, then swap back
	local shoulder, triggers = chord.keys[1], {}
	for i = 2, #chord.keys do triggers[#triggers + 1] = chord.keys[i] end
	local triggerNames = CB.KeysText(triggers)
	local blizzardSlot, oursSlot, ourSpell, theirSpell, sawPlace
	local function finished()
		if editor.activeMode == "PLACE_OR_CLEAR_HELD_ACTION" then sawPlace = true end
		return sawPlace and editor.activeMode == "SELECT_ACTION_TO_PICKUP" and noKeys()
	end
	steps[#steps + 1] = {
		say = function()
			return skip and "(skipped)" or ("Hold %s, press %s to pick it up, let go of %s only, press %s again, let go"):format(
				name, keyName(b), GetBindingText(shoulder), keyName(b))
		end,
		ready = ready(finished),
		settle = 20,
		check = function()
			if skip then return end
			blizzardSlot, oursSlot = theirs[b], first + b - 1
			ourSpell, theirSpell = before[a], beforeAll[blizzardSlot] or "-"
			record(slotText(blizzardSlot) == ourSpell and slotText(oursSlot) == theirSpell,
				("%s: button %d onto Blizzard's same button: swapped"):format(name, b),
				("Blizzard %s, ours %s | wanted %s, %s"):format(slotText(blizzardSlot), slotText(oursSlot), ourSpell, theirSpell))
		end,
		enter = function() sawPlace = false end,
	}
	steps[#steps + 1] = {
		say = function()
			return skip and "(skipped)" or ("Hold %s only, press %s to pick it up, add %s, press %s again, let go"):format(
				triggerNames, keyName(b), GetBindingText(shoulder), keyName(b))
		end,
		ready = ready(finished),
		settle = 20,
		check = function()
			if skip then return end
			record(slotText(oursSlot) == ourSpell and slotText(blizzardSlot) == theirSpell,
				("%s: Blizzard's button %d onto ours: swapped back"):format(name, b),
				("ours %s, Blizzard %s | wanted %s, %s"):format(slotText(oursSlot), slotText(blizzardSlot), ourSpell, theirSpell))
			blizzardUnchanged(name, beforeAll)
		end,
		enter = function() sawPlace = false end,
	}
end

-- play: a chord held in the world shows our slots as they are, and moves nothing
local function playSteps(chord, first)
	local name = CB.RowName(chord)
	local before, beforeAll
	steps[#steps + 1] = {
		say = "Close every window and let go of everything",
		ready = function() return not editor:IsShown() and noKeys() and not InCombatLockdown() end,
		settle = 10,
		check = function() before, beforeAll = row(first), snapshot() end,
	}
	steps[#steps + 1] = {
		say = ("Hold %s, press nothing else, keep holding"):format(name),
		ready = function() return keysExactly(chord.keys) end,
		settle = 20,
		check = function()
			local slots = {}
			for i = 1, 8 do slots[i] = first + i - 1 end
			local shown = shownRow(chord, "SimpleControllerBars")
			record(same(shown, textures(slots)), name .. ": in play our bar shows its slots",
				("shown %s | wanted %s"):format(show(shown), show(textures(slots))))
			record(same(row(first), before), name .. ": in play nothing traded", show(row(first)))
			blizzardUnchanged(name, beforeAll)
		end,
	}
end

local function nextStep()
	current = current + 1
	settle = 0
	local step = steps[current]
	if not step then
		say:SetText("Done: tell Claude")
		T.done = true
		return
	end
	if step.enter then step.enter() end
	say:SetText(("%d/%d  %s"):format(current, #steps, type(step.say) == "function" and step.say() or step.say))
end

panel:SetScript("OnUpdate", function()
	local step = steps[current]
	if not step then return end
	if step.ready() then
		settle = settle + 1
		if settle > (step.settle or 0) then
			step.check()
			nextStep()
		end
	else
		settle = 0
	end
end)

-- start a suite, "bind", "edit" or "play", over every chord switched on
local SUITES = { bind = bindSteps, edit = editSteps, play = playSteps }
function T.Start(suite)
	wipe(steps)
	wipe(T.results)
	T.done = false
	local build = SUITES[suite or "bind"]
	if not build then return "suites: bind, edit, play" end
	local placed = CB.Layout(SimpleControllerBarsDB, CB.IsEmpty)
	for _, chord in ipairs(CB.CHORDS) do
		if placed[chord] then build(chord, placed[chord].first) end
	end
	current = 0
	panel:Show()
	nextStep()
	return #steps .. " steps"
end

-- Watch: free mashing. Every frame the editor is open, each of our bars must show what
-- it holds: the held chord's enlarged bar its traded slots while a trade is on, else
-- its own; the others' small bars their own. A timeline of every change is kept, and
-- each frame that breaks it is flagged with the timeline before it.
local watching, timeline, flags, lastState, lastFlag = false, {}, {}, nil, nil
local function remember(text)
	timeline[#timeline + 1] = ("%.2f %s"):format(GetTime() % 1000, text)
	if #timeline > 400 then table.remove(timeline, 1) end
end
local function heldText()
	local out = {}
	for _, key in ipairs(CB.CHORD_KEYS) do
		if IsKeyDown(key) then out[#out + 1] = key:gsub("^PAD", "") end
	end
	return table.concat(out, "+")
end
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
	if not watching or not editor:IsShown() then return end
	local placed = CB.Layout(SimpleControllerBarsDB, CB.IsEmpty)
	local traded = CB.traded
	local state = ("held %s | mode %s | active %s | traded %s | pickup %s"):format(heldText(), tostring(editor.activeMode),
		activeKey(), traded and (traded.chord.setting .. ">" .. traded.key) or "none", tostring(editor.pickupSlot))
	if state ~= lastState then
		lastState = state
		local rows = {}
		for _, chord in ipairs(CB.CHORDS) do
			if placed[chord] then rows[#rows + 1] = chord.setting .. " " .. show(row(placed[chord].first)) end
		end
		remember(state .. "\n      " .. table.concat(rows, "\n      ") .. "\n      blizzard " .. activeKey() .. " " ..
			(activeKey() ~= "none" and show(barRow(activeKey())) or ""))
	end
	local wrong = {}
	for _, chord in ipairs(CB.CHORDS) do
		local spot = placed[chord]
		if spot then
			local own = {}
			for i = 1, 8 do own[i] = spot.first + i - 1 end
			if traded and traded.chord == chord then
				local slots = {}
				for i, slot in ipairs(traded.theirs) do slots[i] = traded.traded[slot] and slot or own[i] end
				local want, shown = textures(slots), shownRow(chord)
				if not same(shown, want) then wrong[#wrong + 1] = chord.setting .. " enlarged shows " .. show(shown) .. " wanted " .. show(want) end
			else
				local want, shown = textures(own), shownRow(chord, "SimpleControllerBarsBindRest")
				if not same(shown, want) then wrong[#wrong + 1] = chord.setting .. " small shows " .. show(shown) .. " wanted " .. show(want) end
			end
		end
	end
	-- Blizzard's trigger bars show their own spells, also while ours sit in their slots
	for _, key in ipairs(CB.LIT_BARS) do
		local want, shown = {}, {}
		for i, button in ipairs(editBars()[key].actionButtons) do
			local slot = button.action or button:GetAttribute("action")
			if traded and traded.key == key and traded.traded[slot] then slot = traded.chord.first + i - 1 end
			want[i] = tostring(HasAction(slot) and GetActionTexture(slot) or "-")
			shown[i] = shownOf(button)
		end
		if not same(shown, want) then wrong[#wrong + 1] = "Blizzard " .. key .. " shows " .. show(shown) .. " wanted " .. show(want) end
	end
	local flag = #wrong > 0 and table.concat(wrong, "; ") or nil
	if flag and flag ~= lastFlag and #flags < 30 then
		flags[#flags + 1] = ("FLAG %.2f %s\n  before it:\n  %s"):format(GetTime() % 1000, flag, table.concat(timeline, "\n  ", math.max(1, #timeline - 8)))
		last:SetText("FLAG: a bar shows the wrong thing (" .. #flags .. ")")
		last:SetTextColor(1, 0.3, 0.3)
	end
	lastFlag = flag
end)

function T.Watch()
	watching, timeline, flags, lastState, lastFlag = true, {}, {}, nil, nil
	panel:Show()
	say:SetText("Watching: mash away in the bind screen and Edit Action Bar")
	last:SetText("")
	return "watching"
end
function T.Flags() return #flags .. " flags\n" .. table.concat(flags, "\n\n") end
function T.Timeline() return table.concat(timeline, "\n") end

function T.Report() return table.concat(T.results, "\n") end
function T.Stop() panel:Hide() current = #steps + 1 end
