-- An in-game test run for Simple Controller: Bars, installed into the addon for a test
-- session only (python -I tools/guard.py tools/sc_bars_test.py install|remove). A panel at the top of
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
-- what one of our bars of play shows
local function shownOf(button)
	return tostring(button.icon:IsShown() and button.icon:GetTexture() or "-")
end
local function shownRow(chord, prefix)
	local bar = _G[prefix .. chord.setting]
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
	for _, key in ipairs(SimpleController.CHORD_KEYS) do
		if (want[key] or false) ~= (IsKeyDown(key) and true or false) then return false end
	end
	return true
end

local steps, current, settle = {}, 0, 0

local function noKeys()
	for _, key in ipairs(SimpleController.CHORD_KEYS) do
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

-- start a suite over every chord switched on: "play" (the editor's suites come with it)
-- order: each bar's chord held in its order and Cross pressed: the bar the keeper picked
-- (the fire button's cb-held) is that bar; and what it heard of the order (cb-seq), with
-- the mode, for the record
local placedBars = {}
local function orderSteps(chord)
	local name = CB.RowName(chord)
	local n
	for i, each in ipairs(placedBars) do if each == chord then n = i end end
	steps[#steps + 1] = {
		say = "Let go of everything",
		ready = function() return noKeys() and not InCombatLockdown() end,
		settle = 10,
		check = function() end,
	}
	steps[#steps + 1] = {
		say = ("Hold %s one at a time in that order, then press Cross (it casts that bar's Cross)"):format(name),
		ready = function() return SimpleControllerBarsFire8:GetAttribute("cb-held") ~= nil end,
		check = function()
			local keeper = SimpleControllerBarsKeeper
			record(SimpleControllerBarsFire8:GetAttribute("cb-held") == n, name .. ": fired its own bar",
				("fired %s, wanted %s | heard %s in mode %s"):format(tostring(SimpleControllerBarsFire8:GetAttribute("cb-held")), n,
					tostring(keeper:GetAttribute("cb-seq")), tostring(keeper:GetAttribute("cb-mode"))))
		end,
	}
end
-- hear: a trigger held, then a shoulder: whether the keeper heard the shoulder (A L1, B R1,
-- C L2, D R2), in the mode Edit Mode has now
local function hearSteps()
	for _, pair in ipairs({ { "PADLTRIGGER", "PADLSHOULDER" }, { "PADLTRIGGER", "PADRSHOULDER" }, { "PADRTRIGGER", "PADLSHOULDER" }, { "PADRTRIGGER", "PADRSHOULDER" } }) do
		local label = GetBindingText(pair[1]) .. " then " .. GetBindingText(pair[2])
		steps[#steps + 1] = { say = "Let go of everything", ready = noKeys, settle = 10, check = function() end }
		steps[#steps + 1] = {
			say = ("Hold %s, then also %s, and keep holding"):format(GetBindingText(pair[1]), GetBindingText(pair[2])),
			ready = function() return IsKeyDown(pair[1]) and IsKeyDown(pair[2]) end,
			settle = 30,
			check = function()
				local keeper = SimpleControllerBarsKeeper
				local seq = tostring(keeper:GetAttribute("cb-seq"))
				local letter = pair[2] == "PADLSHOULDER" and "A" or "B"
				record(true, label .. (seq:find(letter) and ": heard" or ": silent"), ("seq %s, mode %s, compact %s"):format(seq,
					tostring(keeper:GetAttribute("cb-mode")), tostring(CB.Compact())))
			end,
		}
	end
end
local SUITES = { play = playSteps, order = orderSteps }
function T.Start(suite)
	wipe(steps)
	wipe(T.results)
	T.done = false
	local build = SUITES[suite or "play"]
	if suite == "hear" then build = hearSteps end
	if not build then return "suites: play, order, hear" end
	local placed = CB.placed
	wipe(placedBars)
	for _, chord in ipairs(CB.BARS) do
		if placed[chord] then placedBars[#placedBars + 1] = chord end
	end
	if suite == "hear" then hearSteps() else
		for _, chord in ipairs(placedBars) do build(chord, placed[chord].first) end
	end
	current = 0
	panel:Show()
	nextStep()
	return #steps .. " steps"
end

function T.Report() return table.concat(T.results, "\n") end
function T.Stop() panel:Hide() current = #steps + 1 end
