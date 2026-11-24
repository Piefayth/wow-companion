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
-- A shoulder's chords sit beside the bottom bar, small at rest: the first beside it,
-- the second outward of the first, the third above the second (above the first is
-- Blizzard's own trigger bar). A held chord shows big in its place.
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
local FIRST_PAD_SLOT, LAST_PAD_SLOT = 181, 272 -- Blizzard's controller bars' slots, every page
local GAP = 8 -- between a shoulder's bars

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
		SecureHandlerWrapScript(fire, "OnClick", binder, CB.FireSnippet(i, #shoulder.chords))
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
		for n, chord in ipairs(shoulder.chords) do
			local face = faces(chord)
			local out = n > 1 and face.small:GetWidth() + GAP or 0
			local up = n > 2 and face.small:GetHeight() + GAP or 0
			for _, bar in ipairs({ face.small, face.bar }) do
				CB.Put(bars, bar, shoulder.dir * (BESIDE_BOTTOM + out), y + up, chord)
				CB.ButtonIcons(bar)
			end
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

-- Blizzard's focus on its lit bar, beyond BackgroundFocus: the trigger prompt under
-- it in its glowing focused state (modifierIcon, in play too), and in the bind
-- screen a focus background frame behind it, sparkles on its two halves and a
-- shadow and glow on each button (Blizzard_GamepadActionBars/ActionBarFocusFX.lua).
-- While our chord is held the frames are held invisible by animations of ours (a
-- frame's alpha, over the animations Blizzard plays on what is in it), and the
-- button textures, which Blizzard's own animation leaves visible, are set invisible
-- each frame there (art, not state; measured at alpha 0 by a probe, 2026-11-23). In
-- the bind screen our bar plays the same focus as theirs.
local function glowParts(bar)
	local parts = { bar.EditModeFocusBackground, bar.modifierIcon }
	for _, half in ipairs({ bar.Left, bar.Right }) do
		if half and half.EditModeFocusParticlesSingle then parts[#parts + 1] = half.EditModeFocusParticlesSingle end
	end
	return parts
end

-- Each button carries a square and a round glow with their shadows (Blizzard uses the
-- square ones on the d-pad's four, the round ones on the face buttons'), and the gold
-- checked frame the bind screen shows on every button of the bar it binds to.
local GLOWS = { "SquareGlowFocus", "SquareShadowFocus", "CircleGlowFocus", "CircleShadowFocus", "CheckedTexture" }
local function buttonGlows(bar, alpha)
	for _, button in ipairs(bar.actionButtons) do
		for _, key in ipairs(GLOWS) do
			if button[key] then button[key]:SetAlpha(alpha) end
		end
	end
end

local hiders = {}
local function hiderOf(bar)
	if hiders[bar] then return hiders[bar] end
	local groups = {}
	for _, part in ipairs(glowParts(bar)) do
		local group = part:CreateAnimationGroup()
		group:SetLooping("REPEAT")
		local hold = group:CreateAnimation("Alpha")
		hold:SetTarget(part)
		hold:SetFromAlpha(0)
		hold:SetToAlpha(0)
		hold:SetDuration(CB.HOLD_TIME)
		groups[#groups + 1] = group
	end
	hiders[bar] = groups
	return groups
end

local function glow(bar, on)
	local bg = bar.EditModeFocusBackground
	for _, part in ipairs({ bg.EditBackgroundFocus, bg.FocusParticles1, bg.FocusParticles2, bg.FocusParticles3 }) do
		part:SetShown(on)
	end
	if on then bg.EditFocusAllStart:Play() else bg.EditFocusAllStart:Stop() end
	for i, button in ipairs(bar.actionButtons) do
		local shape = i <= 4 and "Square" or "Circle"
		button[shape .. "GlowFocus"]:SetShown(on)
		button[shape .. "ShadowFocus"]:SetShown(on)
		button.CheckedTexture:SetShown(on)
		local start = button["EditMode" .. shape .. "FocusStartAnim"]
		if on then start:Play() else start:Stop() end
	end
end

local function playAll(groups)
	for _, group in ipairs(groups) do group:Play() end
end

local function stopAll(groups)
	for _, group in ipairs(groups) do group:Stop() end
end

-- One chord's bar on one page unit: both layouts, and what shrinks whichever of
-- Blizzard's bars is lit while it is held.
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
	for _, key in ipairs(CB.LIT_BARS) do face.shrunk[key] = collapsed(unit.actionBars[key], layout) end
	local template = #chord.keys == 3 and "InputPromptThreeIconTemplate" or "InputPromptTwoIconTemplate"
	face.prompt = CB.Prompt(template, chord.keys, face.bar, unit)
	return face
end

-- Held: big, Blizzard's lit bar shrunk. Otherwise small.
local function showFace(face, held, bars)
	face.prompt:SetShown(CB.ShowPrompts())
	if held then
		face.prompt:SetFocused()
		face.hideBig:Stop()
		face.hideSmall:Play()
		-- whichever bar Blizzard lit: in the bind screen it may not be the chord's
		for _, key in ipairs(CB.LIT_BARS) do
			if bars[key]:GetFrameLevel() == CB.ACTIVE_LEVEL then
				playAll(face.shrunk[key])
				playAll(hiderOf(bars[key]))
			end
		end
		if face.bind then glow(face.bar, true) end
		return
	end
	face.prompt:SetPressable()
	face.hideBig:Play()
	face.hideSmall:Stop()
	for _, key in ipairs(CB.LIT_BARS) do
		stopAll(face.shrunk[key])
		stopAll(hiderOf(bars[key]))
		if face.bind then buttonGlows(bars[key], 1) end
	end
	if face.bind then glow(face.bar, false) end
end

local function showShoulder(shoulder, held, bars, faces)
	for _, chord in ipairs(shoulder.chords) do showFace(faces(chord), chord == held, bars) end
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
	return (CB.ChordFor(shoulder.chords, bars[shoulder.targeting]:IsShown(), function(key) return bars[key]:GetFrameLevel() end))
end

-- Blizzard's bind screen hides the real bars and draws its own, so ours get a copy
-- on its page unit, which grows as in play; a chord's press there is Blizzard's own
-- bind, moved onto our bar after (buildBindScreen). The chord held there is read from
-- the buttons down, not from the bar Blizzard lights: its editor does not light again
-- when a trigger joins (L1 + L2, then R2, kept L2's bar lit).
local function heldThere(shoulders)
	for _, shoulder in ipairs(shoulders) do
		local chord = CB.ChordForKeys(shoulder.chords, IsKeyDown)
		if chord then return chord, shoulder end
	end
end

local function buildBindScreen(edit, shoulders)
	local unit = edit.PageUnit
	local bars = unit.actionBars
	local function faces(chord) return chord.bindFace end
	for _, shoulder in ipairs(shoulders) do
		for _, chord in ipairs(shoulder.chords) do
			chord.bindFace = buildFace(chord, unit, "SimpleControllerBarsBind")
			chord.bindFace.bind = true
		end
		showShoulder(shoulder, nil, bars, faces)
	end

	local placed, lit, litShoulder = false, nil, nil
	CB.OnRelayout(function() placed = false end)

	-- The press itself is Blizzard's: it binds into one of its own slots and closes
	-- the screen, as for any bind. A slot of Blizzard's changing while one of our
	-- chords is held (or just let go) is that bind: the spell moves to our chord's
	-- slot for the same button, and Blizzard's slot gets back what it held when the
	-- chord was taken (Blizzard drops what it replaces). Next frame: the change is
	-- seen inside Blizzard's own placing, which reads the cursor after it.
	local pending, token = nil, 0
	local function snapshot()
		local before = {}
		for slot = FIRST_PAD_SLOT, LAST_PAD_SLOT do before[slot] = CB.ActionOf(slot) end
		return before
	end
	local function buttonOf(slot)
		for _, key in ipairs(CB.LIT_BARS) do
			for i, button in ipairs(bars[key].actionButtons) do
				if (button.action or button:GetAttribute("action")) == slot then return i end
			end
		end
	end
	local function same(a, b) return a[1] == b[1] and a[2] == b[2] end
	local watcher = CreateFrame("Frame")
	watcher:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
	watcher:SetScript("OnEvent", function(_, _, slot)
		local was = pending and pending.before[slot]
		if not was or same(was, CB.ActionOf(slot)) then return end
		local chord, i = pending.chord, buttonOf(slot)
		pending = nil
		if not i then return end
		C_Timer.After(0, function()
			CB.AfterCombat(function()
				local ours = chord.first + i - 1
				ClearCursor()
				PickupAction(slot)
				PlaceAction(ours)
				ClearCursor()
				local where = CB.KeysText(chord.keys) .. " + " .. GetBindingText(CB.KEYS[i])
				if CB.PutAction(slot, was) then
					CB.Say(("%s is on %s."):format(GetActionText(ours) or "It", where))
				else
					CB.Say(("It is on %s. What Blizzard's bar had there (%s) could not be put back."):format(where, tostring(was[1])))
				end
			end)
		end)
	end)

	local catch = CreateFrame("Frame", nil, edit)
	catch:SetScript("OnUpdate", function()
		if not placed and not InCombatLockdown() and bars.bottomBar:GetCenter() then
			placed = place(bars, shoulders, faces)
			for _, shoulder in ipairs(shoulders) do showShoulder(shoulder, nil, bars, faces) end
		end
		local held, shoulder
		if CB.Binding(edit) then held, shoulder = heldThere(shoulders) end
		if held ~= lit then
			if litShoulder then showShoulder(litShoulder, nil, bars, faces) end
			if held then showShoulder(shoulder, held, bars, faces) end
			token = token + 1
			if held then
				pending = { chord = held, before = snapshot() }
			else
				local mine = token
				C_Timer.After(1, function() if token == mine then pending = nil end end)
			end
			lit, litShoulder = held, shoulder
		end
		-- every frame while held: the editor lights its bars when it likes, a frame
		-- after the chord changed or later, and must not show one enlarged meanwhile
		if lit then
			for _, key in ipairs(CB.LIT_BARS) do
				if bars[key]:GetFrameLevel() == CB.ACTIVE_LEVEL then
					playAll(lit.bindFace.shrunk[key])
					playAll(hiderOf(bars[key]))
					buttonGlows(bars[key], 0)
				else
					stopAll(lit.bindFace.shrunk[key])
					stopAll(hiderOf(bars[key]))
				end
			end
		end
	end)
end

CB.AtLogin(function()
	if not CB.ControllerMode() then
		return CB.Say("Simple Controller: Bars does nothing while Blizzard's controller interface is off (Options > Controls > Controller).")
	end
	local pageUnit = GamepadMainActionBarFrame and GamepadMainActionBarFrame.PageUnit
	if not pageUnit then return end
	local bars = pageUnit.actionBars
	local placed = CB.Layout(SimpleControllerBarsDB, CB.IsEmpty)
	local shoulders = {}
	for _, shoulder in ipairs(SHOULDERS) do
		shoulder.chords = {}
		for _, chord in ipairs(CB.CHORDS) do
			if chord.shoulder == shoulder.tag and placed[chord] then
				chord.first = placed[chord].first
				shoulder.chords[#shoulder.chords + 1] = chord
			end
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
	CB.OnRelayout(function()
		place(bars, shoulders, ours)
		for _, shoulder in ipairs(shoulders) do showShoulder(shoulder, shoulder.held, bars, ours) end
	end)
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
