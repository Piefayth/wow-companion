-- Two more gamepad bars, on Blizzard's own bar template: L1+L2 and R1+R2, in
-- either order. Each side is a setting (Settings.lua), applied at the next reload.
-- Their slots are Blizzard's own action page 2: 213-220 and 221-228.
--
-- While a shoulder is held Blizzard shows its targeting bar. A watcher parented to
-- that bar takes the eight keys for as long as it is visible; each key's button
-- asks whether the trigger's bar is the active one (frame level 5, ShowHighlight).
-- Yes: the chord, our slot, after an up-click on the hostile bar's cross spends the
-- shoulder's tab-target. No: the targeting bar's own button.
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
-- A chord is not targeting: the game's targeting mode is off while one is held, and the
-- fade Blizzard gives the other bars during targeting is held off the same way.
--
-- Each side takes over Blizzard's class button that its chord opens: L1+L2 the left
-- one (a Druid's forms, a Paladin's auras, pet commands), R1+R2 the right one (a
-- Warrior's stances, pet spells). Its flyout opens from its own OnUpdate while the
-- chord is held, so a state driver keeps that button hidden.
local _, CB = ...

local CONSUME = "GamepadMainActionBarFramePageUnitHostileTargetingActionBarActionButton8"
local SIDES = {
	{ tag = "L", setting = "left", flyout = "LeftClassAction", first = 213, dir = -1, targeting = "friendlyTargetingBar", triggerBars = { "leftBar" },
		keys = { "PADLSHOULDER", "PADLTRIGGER" } },
	{ tag = "R", setting = "right", flyout = "RightClassAction", first = 221, dir = 1, targeting = "hostileTargetingBar", triggerBars = { "rightBar", "stanceBar" },
		keys = { "PADRSHOULDER", "PADRTRIGGER" } },
}
-- Half an expanded bar's width twice: ours and the bottom bar never touch.
local BESIDE_BOTTOM = 270
local BELOW_LEFT = 88

local function buildKeys(side, bars)
	local watch = CB.Watch("ChordBarsWatch" .. side.tag, bars[side.targeting], side.face.bar)
	local bind = { "self:ClearBindings()" }
	side.fires = {}
	for i, key in ipairs(CB.KEYS) do
		local name = "ChordBarsFire" .. side.tag .. i
		local fire = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
		fire:RegisterForClicks("AnyDown", "AnyUp")
		fire:SetAttribute("useOnKeyDown", true)
		fire:SetAttribute("type", "macro")
		local pass = bars[side.targeting].actionButtons[i]:GetName()
		fire:SetAttribute("cb-pass", ("/click %s LeftButton 1\n/click %s LeftButton"):format(pass, pass))
		local cast = CreateFrame("Button", "ChordBarsCast" .. side.tag .. i, UIParent, "SecureActionButtonTemplate")
		cast:RegisterForClicks("AnyDown")
		cast:SetAttribute("useOnKeyDown", true)
		cast:SetAttribute("type", "action")
		cast:SetAttribute("action", side.first + i - 1)
		fire:SetAttribute("cb-chord", ("/click %s LeftButton\n/click %s LeftButton 1"):format(CONSUME, cast:GetName()))
		fire:SetFrameRef("a", bars[side.triggerBars[1]])
		if side.triggerBars[2] then fire:SetFrameRef("b", bars[side.triggerBars[2]]) end
		local shown = side.face.bar.actionButtons[i]
		watch:SetFrameRef("button" .. i, shown)
		watch:SetFrameRef("cover" .. i, CB.Cover(shown))
		fire:SetFrameRef("watch", watch)
		SecureHandlerWrapScript(fire, "OnClick", watch, ([[
			local watch = self:GetFrameRef("watch")
			if not down then
				watch:RunAttribute("cb-release", %d)
				return false
			end
			local a, b = self:GetFrameRef("a"), self:GetFrameRef("b")
			local chord = a:GetFrameLevel() == %d or (b and b:GetFrameLevel() == %d)
			local text = self:GetAttribute("cb-pass")
			if chord then
				watch:RunAttribute("cb-press", %d)
				text = GetActionInfo(%d) == "macro" and self:GetAttribute("cb-macro") or self:GetAttribute("cb-chord")
			end
			self:SetAttribute("macrotext", text)
		]]):format(i, CB.ACTIVE_LEVEL, CB.ACTIVE_LEVEL, i, side.first + i - 1))
		side.fires[i] = fire
		bind[#bind + 1] = ("self:SetBindingClick(true, %q, %q, 'LeftButton')"):format(key, name)
	end
	SecureHandlerWrapScript(watch, "OnShow", watch, table.concat(bind, "\n"))
	SecureHandlerWrapScript(watch, "OnHide", watch, [[
		self:ClearBindings()
		for i = 1, 8 do self:RunAttribute("cb-release", i) end
	]])
end

local function syncMacros(sides)
	for _, side in ipairs(sides) do
		for i, fire in ipairs(side.fires) do
			local slot = side.first + i - 1
			local body = GetActionInfo(slot) == "macro" and GetMacroBody(GetActionText(slot))
			fire:SetAttribute("cb-macro", body and ("/click %s LeftButton\n%s"):format(CONSUME, body) or nil)
		end
	end
end

-- frames(side): that side's bars on this page unit
local function place(bars, sides, frames)
	local _, by = bars.bottomBar:GetCenter()
	local _, ly = bars.leftBar:GetCenter()
	if not by or not ly then return false end
	local y = ly * bars.leftBar:GetEffectiveScale() / bars.bottomBar:GetEffectiveScale() - by - BELOW_LEFT
	for _, side in ipairs(sides) do
		for _, bar in ipairs(frames(side)) do CB.Put(bars, bar, side.dir * BESIDE_BOTTOM, y) end
	end
	return true
end

local function triggerActive(side, bars)
	for _, key in ipairs(side.triggerBars) do
		if bars[key]:GetFrameLevel() == CB.ACTIVE_LEVEL then return true end
	end
	return false
end

local function isChord(side, bars)
	return bars[side.targeting]:IsShown() and triggerActive(side, bars)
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

-- One chord bar on one page unit: both layouts, and what shrinks the trigger's bar.
local function buildFace(side, unit, smallName, bigName)
	local face = {
		small = CreateFrame("Frame", smallName, unit, "GamepadActionBarTemplate"),
		bar = CreateFrame("Frame", bigName, unit, "GamepadActionBarTemplate"),
		shrunk = {},
	}
	for _, bar in ipairs({ face.small, face.bar }) do
		for i = 1, 8 do
			local button = bar.actionButtons[i]
			button:SetAttribute("action", side.first + i - 1)
			button:SetID(side.first + i - 1)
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
	for _, key in ipairs(side.triggerBars) do face.shrunk[key] = collapsed(unit.actionBars[key], layout) end
	face.prompt = CB.Prompt("InputPromptTwoIconTemplate", side.keys, face.bar, unit)
	return face
end

local function showFace(face, held, bars)
	if held then
		face.prompt:SetFocused()
		face.hideBig:Stop()
		face.hideSmall:Play()
		for key, groups in pairs(face.shrunk) do
			if bars[key]:GetFrameLevel() == CB.ACTIVE_LEVEL then playAll(groups) end
		end
	else
		face.prompt:SetPressable()
		face.hideSmall:Stop()
		face.hideBig:Play()
		for _, groups in pairs(face.shrunk) do stopAll(groups) end
	end
end

local function show(side, held, bars)
	if side.held == held then return end
	side.held = held
	if held then
		C_GamepadTargeting.Disable()
		playAll(side.unfaded)
	else
		stopAll(side.unfaded)
	end
	showFace(side.face, held, bars)
	if not held and bars[side.targeting]:IsShown() then C_GamepadTargeting.Enable() end
end

-- Blizzard's bind screen hides the real bars and draws its own, so ours get a copy
-- on its page unit, which grows as in play. While it is binding, a chord's press
-- puts what it holds in our slot (CB.PlaceHeld).
local function heldSide(sides, bars)
	for _, side in ipairs(sides) do
		if IsKeyDown(side.keys[1]) and IsKeyDown(side.keys[2]) and triggerActive(side, bars) then return side end
	end
end

local function buildBindScreen(edit, sides)
	local unit = edit.PageUnit
	local bars = unit.actionBars
	for _, side in ipairs(sides) do
		side.bindFace = buildFace(side, unit, "ChordBarsBindRest" .. side.tag, "ChordBarsBind" .. side.tag)
		showFace(side.bindFace, false, bars)
	end

	local index = {}
	for i, key in ipairs(CB.KEYS) do index[key] = i end
	local placed, lit = false, nil
	local catch = CreateFrame("Frame", nil, edit)
	catch:SetSize(1, 1)
	catch:SetPoint("CENTER")
	catch:SetFrameStrata("DIALOG")
	-- Takes the pad only while a whole chord is held and never passes a press on:
	-- a press handed on from our code would run Blizzard's navigation tainted.
	catch:SetScript("OnGamePadButtonDown", function(_, key)
		local i = index[key]
		if lit and i then
			CB.PlaceHeld(edit, lit.first + i - 1, ("%s + %s + %s"):format(GetBindingText(lit.keys[1]), GetBindingText(lit.keys[2]), GetBindingText(key)))
		end
		return false
	end)
	catch:EnableGamePadButton(false)
	catch:SetScript("OnUpdate", function()
		if not placed and not InCombatLockdown() and bars.bottomBar:GetCenter() then
			placed = place(bars, sides, function(side) return { side.bindFace.small, side.bindFace.bar } end)
		end
		local held = CB.Binding(edit) and heldSide(sides, bars) or nil
		if held ~= lit then
			if lit then showFace(lit.bindFace, false, bars) end
			if held then showFace(held.bindFace, true, bars) end
			catch:EnableGamePadButton(held ~= nil)
			lit = held
		end
	end)
end

CB.AtLogin(function()
	local pageUnit = GamepadMainActionBarFrame and GamepadMainActionBarFrame.PageUnit
	if not pageUnit then return end
	local sides = {}
	for _, side in ipairs(SIDES) do
		if CB.Setting(side.setting) then sides[#sides + 1] = side end
	end
	if #sides == 0 then return end
	local bars = pageUnit.actionBars

	for _, side in ipairs(sides) do
		if pageUnit[side.flyout] then RegisterStateDriver(pageUnit[side.flyout], "visibility", "hide") end
		side.face = buildFace(side, pageUnit, "ChordBarsRest" .. side.tag, "ChordBarsBar" .. side.tag)
		side.unfaded = {}
		for _, key in ipairs({ "leftBar", "rightBar", "bottomBar", "stanceBar" }) do
			side.unfaded[#side.unfaded + 1] = heldAlpha(bars[key], 1)
		end
		buildKeys(side, bars)
	end
	local function ours(side) return { side.face.small, side.face.bar } end
	place(bars, sides, ours)
	if GamepadActionBarEditFrame then buildBindScreen(GamepadActionBarEditFrame, sides) end
	local function replace() CB.AfterCombat(function() place(bars, sides, ours) end) end
	local function resync() CB.AfterCombat(function() syncMacros(sides) end) end
	syncMacros(sides)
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
		for _, side in ipairs(sides) do show(side, isChord(side, bars), bars) end
	end)
end)
