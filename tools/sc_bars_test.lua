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

-- what our enlarged bind-screen bar shows: the picture laid over a button while traded,
-- else its own icon
local function shownRow(chord)
	local bar = _G["SimpleControllerBarsBind" .. chord.setting]
	local out = {}
	for i, button in ipairs(bar.actionButtons) do
		local texture
		for _, region in ipairs({ button:GetRegions() }) do
			local layer, sub = region:GetDrawLayer()
			if region:IsObjectType("Texture") and layer == "ARTWORK" and sub == 7 and region:IsShown() then texture = region:GetTexture() end
		end
		if not texture and button.icon:GetAlpha() > 0 and button.icon:IsShown() then texture = button.icon:GetTexture() end
		out[i] = tostring(texture or "-")
	end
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

local function nextStep()
	current = current + 1
	settle = 0
	local step = steps[current]
	if not step then
		say:SetText("Done: tell Claude")
		T.done = true
		return
	end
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

-- start: every chord switched on, each in the bind screen
function T.Start()
	wipe(steps)
	wipe(T.results)
	T.done = false
	local placed = CB.Layout(SimpleControllerBarsDB, CB.IsEmpty)
	for _, chord in ipairs(CB.CHORDS) do
		if placed[chord] then bindSteps(chord, placed[chord].first) end
	end
	current = 0
	panel:Show()
	nextStep()
	return #steps .. " steps"
end

function T.Report() return table.concat(T.results, "\n") end
function T.Stop() panel:Hide() current = #steps + 1 end
