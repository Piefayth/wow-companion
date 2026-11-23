-- Two more gamepad bars, on Blizzard's own bar template: L1+L2 and R1+R2, in
-- either order (docs/proposals/native-chords.md). Per character, off until asked
-- for: WC.Settings("ChordBars").characters[UnitGUID("player")] = true, then a reload.
--
-- While a shoulder is held Blizzard shows its targeting bar. A watcher parented to
-- that bar takes the eight keys for as long as it is visible; each key's button
-- asks whether the trigger's bar is the active one (frame level 5, ShowHighlight).
-- Yes: the chord, our slot, after an up-click on the hostile bar's cross spends the
-- shoulder's tab-target. No: the targeting bar's own button.
--
-- The bars only display. A Blizzard-template button made by an addon is refused
-- the cast (ADDON_ACTION_FORBIDDEN, 2026-11-20), so a plain secure button casts.
-- A macro in a chord slot did nothing through that button, from inside the chord's
-- own macro, so its text runs in the chord's macro instead, kept current out of combat.
-- A press looks like Blizzard's (ApplyExtraButtonStyles on an expanded bar: 2 lower,
-- the pushed art), done from secure code so it works in a fight.
--
-- Which bar a chord fires shows by size: ours is big and the trigger's own bar small.
-- Sizes are protected in a fight and a shoulder pressed second gives secure code no
-- event, so everything is an animation, which the game plays on protected frames. Ours
-- is two real bars, Blizzard's collapsed and expanded layouts, one hidden by alpha at a
-- time (scaling our buttons flashed oversized); theirs is moved to the collapsed layout.
-- A chord is not targeting: the game's targeting mode is off while one is held, and the
-- fade Blizzard gives the other bars during targeting is held off the same way.
--
-- L3 is one more button, slot 229, under the bottom bar: a round button of the same
-- template, cast the same way. Blizzard's gamepad context holds L3 for auto run and
-- beats a plain keybinding; a non-priority override beats it in play and still loses
-- to the menus' L3 and to shoulder+L3 (centre camera), which are priority.
local M = WC.Module("ChordBars", { combat = "wait" })

local ACTIVE_LEVEL = 5
local CONSUME = "GamepadMainActionBarFramePageUnitHostileTargetingActionBarActionButton8"
local FLYOUTS = {
	"GamepadMainActionBarFramePageUnitLeftClassAction",
	"GamepadMainActionBarFramePageUnitRightClassAction",
}
local SIDES = {
	{ tag = "L", first = 213, dir = -1, targeting = "friendlyTargetingBar", triggerBars = { "leftBar" },
		keys = { "PADLSHOULDER", "PADLTRIGGER" } },
	{ tag = "R", first = 221, dir = 1, targeting = "hostileTargetingBar", triggerBars = { "rightBar", "stanceBar" },
		keys = { "PADRSHOULDER", "PADRTRIGGER" } },
}
-- Half an expanded bar's width twice: ours and the bottom bar never touch.
local BESIDE_BOTTOM = 270
local BELOW_LEFT = 88
local HOLD_TIME = 86400
local PRESS_DROP = 2 -- Blizzard's PUSHED_BUTTON_ANCHOR_OFFSET; its addon may load after this file
local PROMPT_Y = -35 -- where Blizzard's XML puts each bar's trigger prompt
local STICK_SLOT = 229
local STICK_FACE = 8 -- a face button of the template, the round art
local BELOW_BOTTOM = 72 -- clears the bottom bar's own prompt

local PRESS = ([[
	local i = ...
	local button, cover = self:GetFrameRef("button" .. i), self:GetFrameRef("cover" .. i)
	if cover:IsShown() then return end
	cover:Show()
	local point, _, relativePoint, x, y = button:GetPoint(1)
	button:ClearAllPoints()
	button:SetPoint(point, self:GetFrameRef("center"), relativePoint, x, y - %d)
]]):format(PRESS_DROP)

local RELEASE = ([[
	local i = ...
	local button, cover = self:GetFrameRef("button" .. i), self:GetFrameRef("cover" .. i)
	if not cover:IsShown() then return end
	cover:Hide()
	local point, _, relativePoint, x, y = button:GetPoint(1)
	button:ClearAllPoints()
	button:SetPoint(point, self:GetFrameRef("center"), relativePoint, x, y + %d)
]]):format(PRESS_DROP)

-- Blizzard's pushed art over a button, shown by the secure press.
local function buildCover(shown)
	local cover = CreateFrame("Frame", nil, shown, "SecureHandlerBaseTemplate")
	cover:SetFrameLevel(shown:GetFrameLevel() + 5)
	cover:SetAllPoints()
	local art = cover:CreateTexture(nil, "OVERLAY")
	art:SetAllPoints()
	art:SetAtlas(shown.PushedTexture:GetAtlas())
	cover:Hide()
	return cover
end

local function buildKeys(side, bars)
	local watch = CreateFrame("Frame", "WCChordWatch" .. side.tag, bars[side.targeting], "SecureHandlerBaseTemplate")
	watch:SetSize(1, 1)
	watch:SetPoint("CENTER")
	-- Secure code may anchor only to an explicitly protected frame, and the bar is
	-- protected only through its buttons: this one marks the bar's centre.
	local center = CreateFrame("Frame", nil, side.face.bar, "SecureHandlerBaseTemplate")
	center:SetSize(1, 1)
	center:SetPoint("CENTER")
	watch:SetFrameRef("center", center)
	watch:SetAttribute("wc-press", PRESS)
	watch:SetAttribute("wc-release", RELEASE)
	local bind = { "self:ClearBindings()" }
	side.fires = {}
	for i, key in ipairs(WC.GamepadBars.KEYS) do
		local name = "WCChordFire" .. side.tag .. i
		local fire = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
		fire:RegisterForClicks("AnyDown", "AnyUp")
		fire:SetAttribute("useOnKeyDown", true)
		fire:SetAttribute("type", "macro")
		local pass = bars[side.targeting].actionButtons[i]:GetName()
		fire:SetAttribute("wc-pass", ("/click %s LeftButton 1\n/click %s LeftButton"):format(pass, pass))
		local cast = CreateFrame("Button", "WCChordCast" .. side.tag .. i, UIParent, "SecureActionButtonTemplate")
		cast:RegisterForClicks("AnyDown")
		cast:SetAttribute("useOnKeyDown", true)
		cast:SetAttribute("type", "action")
		cast:SetAttribute("action", side.first + i - 1)
		fire:SetAttribute("wc-chord", ("/click %s LeftButton\n/click %s LeftButton 1"):format(CONSUME, cast:GetName()))
		fire:SetFrameRef("a", bars[side.triggerBars[1]])
		if side.triggerBars[2] then fire:SetFrameRef("b", bars[side.triggerBars[2]]) end
		local shown = side.face.bar.actionButtons[i]
		watch:SetFrameRef("button" .. i, shown)
		watch:SetFrameRef("cover" .. i, buildCover(shown))
		fire:SetFrameRef("watch", watch)
		SecureHandlerWrapScript(fire, "OnClick", watch, ([[
			local watch = self:GetFrameRef("watch")
			if not down then
				watch:RunAttribute("wc-release", %d)
				return false
			end
			local a, b = self:GetFrameRef("a"), self:GetFrameRef("b")
			local chord = a:GetFrameLevel() == %d or (b and b:GetFrameLevel() == %d)
			local text = self:GetAttribute("wc-pass")
			if chord then
				watch:RunAttribute("wc-press", %d)
				text = GetActionInfo(%d) == "macro" and self:GetAttribute("wc-macro") or self:GetAttribute("wc-chord")
			end
			self:SetAttribute("macrotext", text)
		]]):format(i, ACTIVE_LEVEL, ACTIVE_LEVEL, i, side.first + i - 1))
		side.fires[i] = fire
		bind[#bind + 1] = ("self:SetBindingClick(true, %q, %q, 'LeftButton')"):format(key, name)
	end
	SecureHandlerWrapScript(watch, "OnShow", watch, table.concat(bind, "\n"))
	SecureHandlerWrapScript(watch, "OnHide", watch, [[
		self:ClearBindings()
		for i = 1, 8 do self:RunAttribute("wc-release", i) end
	]])
end

local function syncMacros()
	for _, side in ipairs(SIDES) do
		for i, fire in ipairs(side.fires) do
			local slot = side.first + i - 1
			local body = GetActionInfo(slot) == "macro" and GetMacroBody(GetActionText(slot))
			fire:SetAttribute("wc-macro", body and ("/click %s LeftButton\n%s"):format(CONSUME, body) or nil)
		end
	end
end

-- frames(side): that side's bars on this page unit
local function place(bars, stick, frames)
	local bottom, left = bars.bottomBar, bars.leftBar
	local _, by = bottom:GetCenter()
	local _, ly = left:GetCenter()
	if not by or not ly then return end
	local scale = bottom:GetEffectiveScale()
	local function put(bar, x, y)
		bar:SetScale(scale / bar:GetParent():GetEffectiveScale())
		bar:ClearAllPoints()
		bar:SetPoint("CENTER", bottom, "CENTER", x, y)
	end
	local y = ly * left:GetEffectiveScale() / scale - by - BELOW_LEFT
	for _, side in ipairs(SIDES) do
		for _, bar in ipairs(frames(side)) do put(bar, side.dir * BESIDE_BOTTOM, y) end
	end
	put(stick, 0, -BELOW_BOTTOM)
end

-- A child of Blizzard's own L2+R2 prompt, so it is shown exactly when theirs is.
local function buildPrompt(template, keys, under, pageUnit)
	local prompt = CreateFrame("Frame", nil, pageUnit.CenteredIcons, template)
	for i, key in ipairs(keys) do prompt:SetPromptInputIconKey(i, key) end
	prompt:SetUseDropShadow(true)
	prompt:RefreshInputPromptSize()
	prompt:SetPoint("CENTER", under, "CENTER", 0, PROMPT_Y)
	return prompt
end

-- The template's other seven buttons go under a hidden parent, so nothing of
-- Blizzard's can show them again.
local function stickBar(name, pageUnit)
	local bar = CreateFrame("Frame", name, pageUnit, "GamepadActionBarTemplate")
	local shown = bar.actionButtons[STICK_FACE]
	local unused = CreateFrame("Frame", nil, bar)
	unused:Hide()
	for i, button in ipairs(bar.actionButtons) do
		if i ~= STICK_FACE then button:SetParent(unused) end
	end
	shown:SetAttribute("action", STICK_SLOT)
	shown:SetID(STICK_SLOT)
	shown:UpdateAction()
	bar:CollapseActionButtons()
	bar:HideButtonIcons()
	bar:Show()
	buildPrompt("InputPromptOneIconTemplate", { "PADLSTICK" }, bar, pageUnit)
	return bar, shown
end

local function buildStick(pageUnit)
	local bar, shown = stickBar("WCStickBar", pageUnit)
	local center = CreateFrame("Frame", nil, bar, "SecureHandlerBaseTemplate")
	center:SetSize(1, 1)
	center:SetPoint("CENTER")
	shown:ClearAllPoints()
	shown:SetPoint("CENTER", center, "CENTER")

	local watch = CreateFrame("Frame", nil, bar, "SecureHandlerBaseTemplate")
	watch:SetFrameRef("center", center)
	watch:SetFrameRef("button1", shown)
	watch:SetFrameRef("cover1", buildCover(shown))
	watch:SetAttribute("wc-press", PRESS)
	watch:SetAttribute("wc-release", RELEASE)

	local cast = CreateFrame("Button", "WCStickCast", UIParent, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
	cast:RegisterForClicks("AnyDown", "AnyUp")
	cast:SetAttribute("useOnKeyDown", true)
	cast:SetAttribute("type", "action")
	cast:SetAttribute("action", STICK_SLOT)
	cast:SetFrameRef("watch", watch)
	SecureHandlerWrapScript(cast, "OnClick", watch, [[
		local watch = self:GetFrameRef("watch")
		if not down then
			watch:RunAttribute("wc-release", 1)
			return false
		end
		watch:RunAttribute("wc-press", 1)
	]])
	SetOverrideBindingClick(cast, false, "PADLSTICK", "WCStickCast", "LeftButton")
	return bar
end

local function triggerActive(side, bars)
	for _, key in ipairs(side.triggerBars) do
		if bars[key]:GetFrameLevel() == ACTIVE_LEVEL then return true end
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
	grow:SetDuration(HOLD_TIME)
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
	hold:SetDuration(HOLD_TIME)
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
	dim:SetDuration(HOLD_TIME)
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
	face.prompt = buildPrompt("InputPromptTwoIconTemplate", side.keys, face.bar, unit)
	return face
end

local function showFace(face, held, bars)
	if held then
		face.prompt:SetFocused()
		face.hideBig:Stop()
		face.hideSmall:Play()
		for key, groups in pairs(face.shrunk) do
			if bars[key]:GetFrameLevel() == ACTIVE_LEVEL then playAll(groups) end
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

-- Blizzard's bind screen (GamepadActionBarEditFrame) hides the real bars and draws
-- its own, so ours get a copy on its page unit, which grows as in play. It knows
-- only its own slots: while it is binding, a chord's press or L3 puts what it holds
-- in our slot the way it places its own (AssignActionToGamepadStandardSlot).
-- Its state is only read; it stays open, since closing it from here would taint it.
local function heldSide(bars)
	for _, side in ipairs(SIDES) do
		if IsKeyDown(side.keys[1]) and IsKeyDown(side.keys[2]) and triggerActive(side, bars) then return side end
	end
end

local function placeHeld(edit, slot, where)
	local name = edit.BindingInfoFrame.ActionName:GetText() or "It"
	ClearCursor()
	local ok = pcall(edit.pickupFunc, unpack(edit.pickupParams))
	if not ok or not GetCursorInfo() then
		ClearCursor()
		return WC.Say(("Could not pick up %s to bind it."):format(name))
	end
	PlaceAction(slot)
	local replaced = GetCursorInfo() ~= nil
	ClearCursor()
	WC.Say(("%s is on %s%s. Circle closes the bind screen."):format(name, where, replaced and ", replacing what was there" or ""))
end

local function buildBindScreen(edit)
	local unit = edit.PageUnit
	local bars = unit.actionBars
	local stick = stickBar("WCStickBindBar", unit)
	for _, side in ipairs(SIDES) do
		side.bindFace = buildFace(side, unit, "WCChordBindRest" .. side.tag, "WCChordBind" .. side.tag)
		showFace(side.bindFace, false, bars)
	end

	local index = {}
	for i, key in ipairs(WC.GamepadBars.KEYS) do index[key] = i end
	local placed, lit, stickDown = false, nil, false
	local catch = CreateFrame("Frame", nil, edit)
	catch:SetSize(1, 1)
	catch:SetPoint("CENTER")
	catch:SetFrameStrata("DIALOG")
	-- Takes the pad only while a whole chord is held and never passes a press on:
	-- a press handed on from our code would run Blizzard's navigation tainted.
	catch:SetScript("OnGamePadButtonDown", function(_, key)
		local i = index[key]
		if lit and i then
			placeHeld(edit, lit.first + i - 1, ("%s1+%s2 + %s"):format(lit.tag, lit.tag, WowCompanion_Glyph(key)))
		end
		return false
	end)
	catch:EnableGamePadButton(false)
	catch:SetScript("OnShow", function() stickDown = IsKeyDown("PADLSTICK") end)
	catch:SetScript("OnUpdate", function()
		local binding = edit.activeMode == "BIND_ACTION" and not InCombatLockdown() and not GamepadRadial:IsShown()
		if not placed and not InCombatLockdown() and bars.bottomBar:GetCenter() then
			placed = true
			place(bars, stick, function(side) return { side.bindFace.small, side.bindFace.bar } end)
		end
		-- Blizzard blocks L3 on this screen, so it is read rather than caught.
		local down = IsKeyDown("PADLSTICK")
		if down and not stickDown and binding then placeHeld(edit, STICK_SLOT, "L3") end
		stickDown = down
		local held = binding and heldSide(bars) or nil
		if held ~= lit then
			if lit then showFace(lit.bindFace, false, bars) end
			if held then showFace(held.bindFace, true, bars) end
			catch:EnableGamePadButton(held ~= nil)
			lit = held
		end
	end)
end

function M:Enable()
	local db = WC.Settings("ChordBars", { characters = {} })
	if not db.characters[UnitGUID("player")] or _G.WCChordBarL then return end
	local pageUnit = GamepadMainActionBarFrame and GamepadMainActionBarFrame.PageUnit
	if not pageUnit then return end
	local bars = pageUnit.actionBars

	for _, name in ipairs(FLYOUTS) do
		if _G[name] then RegisterStateDriver(_G[name], "visibility", "hide") end
	end
	for _, side in ipairs(SIDES) do
		side.face = buildFace(side, pageUnit, "WCChordBarRest" .. side.tag, "WCChordBar" .. side.tag)
		side.unfaded = {}
		for _, key in ipairs({ "leftBar", "rightBar", "bottomBar", "stanceBar" }) do
			side.unfaded[#side.unfaded + 1] = heldAlpha(bars[key], 1)
		end
		buildKeys(side, bars)
	end
	local stick = buildStick(pageUnit)
	local function ours(side) return { side.face.small, side.face.bar } end
	place(bars, stick, ours)
	if GamepadActionBarEditFrame then buildBindScreen(GamepadActionBarEditFrame) end
	local function replace() WC.AfterCombat(function() place(bars, stick, ours) end) end
	local function resync() WC.AfterCombat(syncMacros) end
	syncMacros()
	self:Event("PLAYER_ENTERING_WORLD", function() replace() resync() end)
	self:Event("EDIT_MODE_LAYOUTS_UPDATED", replace)
	self:Event("ACTIONBAR_SLOT_CHANGED", resync)
	self:Event("UPDATE_MACROS", resync)

	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function()
		for _, side in ipairs(SIDES) do show(side, isChord(side, bars), bars) end
	end)
end
