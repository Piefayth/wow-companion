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
	local center = CreateFrame("Frame", nil, side.bar, "SecureHandlerBaseTemplate")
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
		local shown = side.bar.actionButtons[i]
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

local function place(bars, stick)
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
		put(side.small, side.dir * BESIDE_BOTTOM, y)
		put(side.bar, side.dir * BESIDE_BOTTOM, y)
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
local function buildStick(pageUnit)
	local bar = CreateFrame("Frame", "WCStickBar", pageUnit, "GamepadActionBarTemplate")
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
	buildPrompt("InputPromptOneIconTemplate", { "PADLSTICK" }, bar, pageUnit)
	return bar
end

local function isChord(side, bars)
	if not bars[side.targeting]:IsShown() then return false end
	for _, key in ipairs(side.triggerBars) do
		if bars[key]:GetFrameLevel() == ACTIVE_LEVEL then return true end
	end
	return false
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

local function show(side, held, bars)
	if side.held == held then return end
	side.held = held
	if held then
		C_GamepadTargeting.Disable()
		side.prompt:SetFocused()
		side.hideBig:Stop()
		side.hideSmall:Play()
		playAll(side.unfaded)
		for key, groups in pairs(side.shrunk) do
			if bars[key]:GetFrameLevel() == ACTIVE_LEVEL then playAll(groups) end
		end
	else
		side.prompt:SetPressable()
		side.hideSmall:Stop()
		side.hideBig:Play()
		stopAll(side.unfaded)
		for _, groups in pairs(side.shrunk) do stopAll(groups) end
		if bars[side.targeting]:IsShown() then C_GamepadTargeting.Enable() end
	end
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
		side.small = CreateFrame("Frame", "WCChordBarRest" .. side.tag, pageUnit, "GamepadActionBarTemplate")
		side.bar = CreateFrame("Frame", "WCChordBar" .. side.tag, pageUnit, "GamepadActionBarTemplate")
		for _, bar in ipairs({ side.small, side.bar }) do
			for i = 1, 8 do
				local button = bar.actionButtons[i]
				button:SetAttribute("action", side.first + i - 1)
				button:SetID(side.first + i - 1)
				button:UpdateAction()
			end
		end
		side.small:CollapseActionButtons()
		side.bar:ExpandActionButtons()
		side.bar.BackgroundFocus:Show()
		for _, bar in ipairs({ side.small, side.bar }) do
			bar:HideButtonIcons()
			bar:Show()
		end
		side.hideSmall, side.hideBig = heldAlpha(side.small, 0), heldAlpha(side.bar, 0)
		side.unfaded = {}
		for _, key in ipairs({ "leftBar", "rightBar", "bottomBar", "stanceBar" }) do
			side.unfaded[#side.unfaded + 1] = heldAlpha(bars[key], 1)
		end
		local layout = measure(side.bar, side.small)
		side.shrunk = {}
		for _, key in ipairs(side.triggerBars) do side.shrunk[key] = collapsed(bars[key], layout) end
		side.prompt = buildPrompt("InputPromptTwoIconTemplate", side.keys, side.bar, pageUnit)
		buildKeys(side, bars)
	end
	local stick = buildStick(pageUnit)
	place(bars, stick)
	local function replace() WC.AfterCombat(function() place(bars, stick) end) end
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
