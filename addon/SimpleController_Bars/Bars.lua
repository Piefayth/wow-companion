-- The chord bars, on Blizzard's own bar template: up to six chords (CB.CHORDS), a
-- shoulder with L2, R2 or both, in any order. Each is a setting (Settings.lua),
-- applied at the next reload.
--
-- While a shoulder is held Blizzard shows its targeting bar. A watcher parented to
-- that bar takes the eight keys for as long as it is visible; each key's button
-- asks which of the shoulder's chords has its bar lit (frame level 5, ShowHighlight;
-- Blizzard lights one bar at a time). One lit: that chord, its slot, after an up-click
-- on the hostile bar's cross spends the shoulder's tab-target. None: the targeting
-- bar's own button.
--
-- The bars only display. A Blizzard-template button made by an addon is refused
-- the cast (ADDON_ACTION_FORBIDDEN), so a plain secure button casts. A macro in a
-- chord slot did nothing through that button, from inside the chord's own macro,
-- so its text runs in the chord's macro instead, kept current out of combat.
--
-- Which bar a chord fires shows by size: ours is big and the trigger's own bar small.
-- Sizes are protected in a fight and a shoulder pressed second gives secure code no
-- event, so everything is an animation, which the game plays on protected frames. Ours
-- is two real bars, Blizzard's collapsed and expanded layouts, one hidden by alpha at a
-- time (scaling our buttons flashed oversized); theirs is moved to the collapsed layout.
-- A shoulder's chords share one place beside the bottom bar: at rest its first chord
-- shows small, and a held chord shows big there in its place.
-- A chord is not targeting: the game's targeting mode is off while one is held, and the
-- fade Blizzard gives the other bars during targeting is held off the same way.
--
-- L1+L2 and R1+R2 take over Blizzard's class button they open (a `flyout`): its
-- flyout opens from its own OnUpdate while the chord is held, so a state driver keeps
-- that button hidden.
local _, CB = ...

local CONSUME = "GamepadMainActionBarFramePageUnitHostileTargetingActionBarActionButton8"
local SHOULDERS = {
	{ tag = "L", targeting = "friendlyTargetingBar", dir = -1 },
	{ tag = "R", targeting = "hostileTargetingBar", dir = 1 },
}
-- Half an expanded bar's width twice: ours and the bottom bar never touch.
local BESIDE_BOTTOM = 270
local BELOW_LEFT = 88

local function litNow(chord, bars)
	for _, key in ipairs(chord.lit) do
		if bars[key]:GetFrameLevel() == CB.ACTIVE_LEVEL then return true end
	end
	return false
end

-- One shoulder's keys: a button per key that picks the chord whose bar is lit.
local function buildKeys(shoulder, bars)
	local binder = CreateFrame("Frame", nil, bars[shoulder.targeting], "SecureHandlerBaseTemplate")
	for n, chord in ipairs(shoulder.chords) do
		local watch = CB.Watch(nil, chord.face.bar, chord.face.bar)
		for i, shown in ipairs(chord.face.bar.actionButtons) do
			watch:SetFrameRef("button" .. i, shown)
			watch:SetFrameRef("cover" .. i, CB.Cover(shown))
		end
		binder:SetFrameRef("watch" .. n, watch)
		chord.watch = watch
	end
	local bind = { "self:ClearBindings()" }
	shoulder.fires = {}
	for i, key in ipairs(CB.KEYS) do
		local name = "SimpleControllerBarsFire" .. shoulder.tag .. i
		local fire = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
		fire:RegisterForClicks("AnyDown", "AnyUp")
		fire:SetAttribute("useOnKeyDown", true)
		fire:SetAttribute("type", "macro")
		local pass = bars[shoulder.targeting].actionButtons[i]:GetName()
		fire:SetAttribute("cb-pass", ("/click %s LeftButton 1\n/click %s LeftButton"):format(pass, pass))
		for n, chord in ipairs(shoulder.chords) do
			local cast = CreateFrame("Button", ("SimpleControllerBarsCast%s%d"):format(chord.setting, i), UIParent, "SecureActionButtonTemplate")
			cast:RegisterForClicks("AnyDown")
			cast:SetAttribute("useOnKeyDown", true)
			cast:SetAttribute("type", "action")
			cast:SetAttribute("action", chord.first + i - 1)
			fire:SetAttribute("cb-chord" .. n, ("/click %s LeftButton\n/click %s LeftButton 1"):format(CONSUME, cast:GetName()))
			fire:SetAttribute("cb-slot" .. n, chord.first + i - 1)
			fire:SetFrameRef("a" .. n, bars[chord.lit[1]])
			if chord.lit[2] then fire:SetFrameRef("b" .. n, bars[chord.lit[2]]) end
			fire:SetFrameRef("watch" .. n, chord.watch)
		end
		SecureHandlerWrapScript(fire, "OnClick", binder, ([[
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
		]]):format(i, #shoulder.chords, CB.ACTIVE_LEVEL, CB.ACTIVE_LEVEL, i))
		shoulder.fires[i] = fire
		bind[#bind + 1] = ("self:SetBindingClick(true, %q, %q, 'LeftButton')"):format(key, name)
	end
	SecureHandlerWrapScript(binder, "OnShow", binder, table.concat(bind, "\n"))
	SecureHandlerWrapScript(binder, "OnHide", binder, ([[
		self:ClearBindings()
		for n = 1, %d do
			local watch = self:GetFrameRef("watch" .. n)
			for i = 1, 8 do watch:RunAttribute("cb-release", i) end
		end
	]]):format(#shoulder.chords))
end

local function syncMacros(shoulders)
	for _, shoulder in ipairs(shoulders) do
		for i, fire in ipairs(shoulder.fires) do
			for n, chord in ipairs(shoulder.chords) do
				local slot = chord.first + i - 1
				local body = GetActionInfo(slot) == "macro" and GetMacroBody(GetActionText(slot))
				fire:SetAttribute("cb-macro" .. n, body and ("/click %s LeftButton\n%s"):format(CONSUME, body) or nil)
			end
		end
	end
end

-- faces(chord): that chord's bars on this page unit
local function place(bars, shoulders, faces)
	local _, by = bars.bottomBar:GetCenter()
	local _, ly = bars.leftBar:GetCenter()
	if not by or not ly then return false end
	local y = ly * bars.leftBar:GetEffectiveScale() / bars.bottomBar:GetEffectiveScale() - by - BELOW_LEFT
	for _, shoulder in ipairs(shoulders) do
		for _, chord in ipairs(shoulder.chords) do
			local face = faces(chord)
			for _, bar in ipairs({ face.small, face.bar }) do CB.Put(bars, bar, shoulder.dir * BESIDE_BOTTOM, y) end
		end
	end
	return true
end

-- What each button does between the two layouts.
local function measure(big, small)
	local layout = {}
	for i, button in ipairs(big.actionButtons) do
		local other = small.actionButtons[i]
		local _, _, _, x, y = button:GetPoint(1)
		local _, _, _, ox, oy = other:GetPoint(1)
		layout[i] = { x = x - ox, y = y - oy, size = button:GetWidth() / other:GetWidth() }
	end
	return layout
end

-- Jumps to a size and an offset, as Blizzard's bars do, and stays until stopped.
local function moved(button, scale, x, y)
	local group = button:CreateAnimationGroup()
	local grow = group:CreateAnimation("Scale")
	grow:SetDuration(CB.HOLD_TIME)
	grow:SetScaleFrom(scale, scale)
	grow:SetScaleTo(scale, scale)
	grow:SetOrigin("CENTER", 0, 0)
	local slide = group:CreateAnimation("Translation")
	slide:SetDuration(0)
	slide:SetOffset(x, y)
	return group
end

local function heldAlpha(bar, alpha)
	local group = bar:CreateAnimationGroup()
	group:SetLooping("REPEAT")
	local hold = group:CreateAnimation("Alpha")
	hold:SetFromAlpha(alpha)
	hold:SetToAlpha(alpha)
	hold:SetDuration(CB.HOLD_TIME)
	return group
end

local function collapsed(bar, layout)
	local groups = {}
	for i, button in ipairs(bar.actionButtons) do
		groups[i] = moved(button, 1 / layout[i].size, -layout[i].x, -layout[i].y)
	end
	local group = bar:CreateAnimationGroup()
	local dim = group:CreateAnimation("Alpha")
	dim:SetTarget(bar.BackgroundFocus)
	dim:SetFromAlpha(0)
	dim:SetToAlpha(0)
	dim:SetDuration(CB.HOLD_TIME)
	groups[#groups + 1] = group
	return groups
end

local function playAll(groups)
	for _, group in ipairs(groups) do group:Play() end
end

local function stopAll(groups)
	for _, group in ipairs(groups) do group:Stop() end
end

-- One chord's bar on one page unit: both layouts, and what shrinks the lit bar.
local function buildFace(chord, unit, prefix)
	local face = {
		small = CreateFrame("Frame", prefix .. "Rest" .. chord.setting, unit, "GamepadActionBarTemplate"),
		bar = CreateFrame("Frame", prefix .. chord.setting, unit, "GamepadActionBarTemplate"),
		shrunk = {},
	}
	for _, bar in ipairs({ face.small, face.bar }) do
		for i = 1, 8 do
			local button = bar.actionButtons[i]
			button:SetAttribute("action", chord.first + i - 1)
			button:SetID(chord.first + i - 1)
			button:UpdateAction()
		end
	end
	face.small:CollapseActionButtons()
	face.bar:ExpandActionButtons()
	face.bar.BackgroundFocus:Show()
	for _, bar in ipairs({ face.small, face.bar }) do
		bar:HideButtonIcons()
		bar:Show()
	end
	face.hideSmall, face.hideBig = heldAlpha(face.small, 0), heldAlpha(face.bar, 0)
	local layout = measure(face.bar, face.small)
	for _, key in ipairs(chord.lit) do face.shrunk[key] = collapsed(unit.actionBars[key], layout) end
	local template = #chord.keys == 3 and "InputPromptThreeIconTemplate" or "InputPromptTwoIconTemplate"
	face.prompt = CB.Prompt(template, chord.keys, face.bar, unit)
	return face
end

-- "held": big, the lit bar shrunk; "rest": small; "away": neither (another chord
-- of the same shoulder has the place).
local function showFace(face, state, bars)
	face.prompt:SetShown(state ~= "away")
	if state == "held" then
		face.prompt:SetFocused()
		face.hideBig:Stop()
		face.hideSmall:Play()
		for key, groups in pairs(face.shrunk) do
			if bars[key]:GetFrameLevel() == CB.ACTIVE_LEVEL then playAll(groups) end
		end
		return
	end
	face.prompt:SetPressable()
	face.hideBig:Play()
	if state == "rest" then face.hideSmall:Stop() else face.hideSmall:Play() end
	for _, groups in pairs(face.shrunk) do stopAll(groups) end
end

local function showShoulder(shoulder, held, bars, faces)
	for n, chord in ipairs(shoulder.chords) do
		local state = chord == held and "held" or (not held and n == 1) and "rest" or "away"
		showFace(faces(chord), state, bars)
	end
end

local function show(shoulder, held, bars)
	if shoulder.held == held then return end
	local was = shoulder.held
	shoulder.held = held
	if held and not was then
		C_GamepadTargeting.Disable()
		playAll(shoulder.unfaded)
	elseif was and not held then
		stopAll(shoulder.unfaded)
	end
	showShoulder(shoulder, held, bars, function(chord) return chord.face end)
	if not held and bars[shoulder.targeting]:IsShown() then C_GamepadTargeting.Enable() end
end

local function heldChord(shoulder, bars)
	if not bars[shoulder.targeting]:IsShown() then return nil end
	for _, chord in ipairs(shoulder.chords) do
		if litNow(chord, bars) then return chord end
	end
end

-- Blizzard's bind screen hides the real bars and draws its own, so ours get a copy
-- on its page unit, which grows as in play. While it is binding, a chord's press
-- puts what it holds in our slot (CB.PlaceHeld). It shows no targeting bars, so a
-- chord there is all its keys down and its bar lit.
local function heldThere(shoulders, bars)
	for _, shoulder in ipairs(shoulders) do
		for _, chord in ipairs(shoulder.chords) do
			local down = litNow(chord, bars)
			for _, key in ipairs(chord.keys) do down = down and IsKeyDown(key) end
			if down then return chord, shoulder end
		end
	end
end

local function buildBindScreen(edit, shoulders)
	local unit = edit.PageUnit
	local bars = unit.actionBars
	local function faces(chord) return chord.bindFace end
	for _, shoulder in ipairs(shoulders) do
		for _, chord in ipairs(shoulder.chords) do chord.bindFace = buildFace(chord, unit, "SimpleControllerBarsBind") end
		showShoulder(shoulder, nil, bars, faces)
	end

	local index = {}
	for i, key in ipairs(CB.KEYS) do index[key] = i end
	local placed, lit, litShoulder = false, nil, nil
	local catch = CreateFrame("Frame", nil, edit)
	catch:SetSize(1, 1)
	catch:SetPoint("CENTER")
	catch:SetFrameStrata("DIALOG")
	-- Takes the pad only while a whole chord is held and never passes a press on:
	-- a press handed on from our code would run Blizzard's navigation tainted.
	catch:SetScript("OnGamePadButtonDown", function(_, key)
		local i = index[key]
		if lit and i then
			CB.PlaceHeld(edit, lit.first + i - 1, CB.KeysText(lit.keys) .. " + " .. GetBindingText(key))
		end
		return false
	end)
	catch:EnableGamePadButton(false)
	catch:SetScript("OnUpdate", function()
		if not placed and not InCombatLockdown() and bars.bottomBar:GetCenter() then
			placed = place(bars, shoulders, faces)
		end
		local held, shoulder
		if CB.Binding(edit) then held, shoulder = heldThere(shoulders, bars) end
		if held ~= lit then
			if litShoulder then showShoulder(litShoulder, nil, bars, faces) end
			if held then showShoulder(shoulder, held, bars, faces) end
			catch:EnableGamePadButton(held ~= nil)
			lit, litShoulder = held, shoulder
		end
	end)
end

CB.AtLogin(function()
	local pageUnit = GamepadMainActionBarFrame and GamepadMainActionBarFrame.PageUnit
	if not pageUnit then return end
	local bars = pageUnit.actionBars
	local shoulders = {}
	for s, shoulder in ipairs(SHOULDERS) do
		shoulder.chords = {}
		for _, chord in ipairs(CB.CHORDS) do
			if chord.shoulder == s and CB.Setting(chord.setting) then shoulder.chords[#shoulder.chords + 1] = chord end
		end
		if #shoulder.chords > 0 then shoulders[#shoulders + 1] = shoulder end
	end
	if #shoulders == 0 then return end

	for _, shoulder in ipairs(shoulders) do
		for _, chord in ipairs(shoulder.chords) do
			if chord.flyout and pageUnit[chord.flyout] then RegisterStateDriver(pageUnit[chord.flyout], "visibility", "hide") end
			chord.face = buildFace(chord, pageUnit, "SimpleControllerBars")
		end
		shoulder.unfaded = {}
		for _, key in ipairs({ "leftBar", "rightBar", "bottomBar", "stanceBar" }) do
			shoulder.unfaded[#shoulder.unfaded + 1] = heldAlpha(bars[key], 1)
		end
		buildKeys(shoulder, bars)
		showShoulder(shoulder, nil, bars, function(chord) return chord.face end)
	end
	local function ours(chord) return chord.face end
	place(bars, shoulders, ours)
	if GamepadActionBarEditFrame then buildBindScreen(GamepadActionBarEditFrame, shoulders) end
	local function replace() CB.AfterCombat(function() place(bars, shoulders, ours) end) end
	local function resync() CB.AfterCombat(function() syncMacros(shoulders) end) end
	syncMacros(shoulders)
	local events = CreateFrame("Frame")
	for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "EDIT_MODE_LAYOUTS_UPDATED", "ACTIONBAR_SLOT_CHANGED", "UPDATE_MACROS" }) do
		events:RegisterEvent(event)
	end
	events:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_ENTERING_WORLD" or event == "EDIT_MODE_LAYOUTS_UPDATED" then replace() end
		if event ~= "EDIT_MODE_LAYOUTS_UPDATED" then resync() end
	end)

	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function()
		for _, shoulder in ipairs(shoulders) do show(shoulder, heldChord(shoulder, bars), bars) end
	end)
end)
