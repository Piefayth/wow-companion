-- What the bars and the extra buttons share: the settings, the after-combat queue,
-- a notice, the eight keys of a gamepad bar, and the press look.
local _, CB = ...

-- Each bar's buttons in Blizzard's order: d-pad left, up, right, down; square,
-- triangle, circle, cross.
CB.KEYS = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" }
CB.PRESS_DROP = 2 -- Blizzard's PUSHED_BUTTON_ANCHOR_OFFSET; its addon may load after this one
CB.HOLD_TIME = 86400
CB.ACTIVE_LEVEL = 5 -- the frame level Blizzard raises the active gamepad bar to
CB.PROMPT_Y = -35 -- where Blizzard's XML puts each bar's trigger prompt

-- The six chords the game lets us tell apart (docs/proposals/native-chords.md): a
-- shoulder, which shows its targeting bar, with L2, R2 or both, which light a bar of
-- Blizzard's (`lit`). Each is a setting; `first` is its first of eight slots: the
-- first two on Blizzard's action page 2, the rest on keyboard action bars 6-8,
-- which a controller player never sees. `without` is what the chord does with
-- this addon off, which turning it on takes over.
CB.CHORDS = {
	{ setting = "left", shoulder = 1, first = 213, on = true, lit = { "leftBar" },
		keys = { "PADLSHOULDER", "PADLTRIGGER" }, flyout = "LeftClassAction",
		without = "opens your class's flyout (a Druid's forms, a Paladin's auras) or your pet's commands. Turning this on hides that flyout" },
	{ setting = "leftCross", shoulder = 1, first = 145, on = false, lit = { "rightBar", "stanceBar" },
		keys = { "PADLSHOULDER", "PADRTRIGGER" },
		without = "casts from your R2 bar. Turning this on takes that over: while L1 is held, R2's buttons cast from this bar instead" },
	{ setting = "leftBoth", shoulder = 1, first = 153, on = false, lit = { "bottomBar" },
		keys = { "PADLSHOULDER", "PADLTRIGGER", "PADRTRIGGER" },
		without = "casts from your L2 + R2 bar. Turning this on takes that over: while L1 is held, L2 + R2's buttons cast from this bar instead" },
	{ setting = "right", shoulder = 2, first = 221, on = true, lit = { "rightBar", "stanceBar" },
		keys = { "PADRSHOULDER", "PADRTRIGGER" }, flyout = "RightClassAction",
		without = "opens your class's flyout (a Warrior's stances) or your pet's spells. Turning this on hides that flyout" },
	{ setting = "rightCross", shoulder = 2, first = 161, on = false, lit = { "leftBar" },
		keys = { "PADRSHOULDER", "PADLTRIGGER" },
		without = "casts from your L2 bar. Turning this on takes that over: while R1 is held, L2's buttons cast from this bar instead" },
	{ setting = "rightBoth", shoulder = 2, first = 169, on = false, lit = { "bottomBar" },
		keys = { "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER" },
		without = "casts from your L2 + R2 bar. Turning this on takes that over: while R1 is held, L2 + R2's buttons cast from this bar instead" },
}

function CB.KeysText(keys, sep)
	local names = {}
	for i, key in ipairs(keys) do names[i] = GetBindingText(key) end
	return table.concat(names, sep or " + ")
end

-- SimpleControllerBarsDB, per character: filled with each setting's default by Settings.lua,
-- which registers before the bars are built.
function CB.Setting(key) return SimpleControllerBarsDB[key] end

local afterCombat = {}
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_LOGIN")
local atLogin = {}
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		SimpleControllerBarsDB = SimpleControllerBarsDB or {}
		for _, fn in ipairs(atLogin) do fn() end
		return
	end
	local queued = afterCombat
	afterCombat = {}
	for _, fn in ipairs(queued) do fn() end
end)

function CB.AtLogin(fn) atLogin[#atLogin + 1] = fn end

function CB.AfterCombat(fn)
	if InCombatLockdown() then afterCombat[#afterCombat + 1] = fn else fn() end
end

-- A line in the middle of the screen that fades: chat is Blizzard's frame.
local notice
function CB.Say(text)
	if not notice then
		notice = CreateFrame("Frame", nil, UIParent)
		notice:SetSize(800, 40)
		notice:SetPoint("TOP", 0, -180)
		notice:SetFrameStrata("DIALOG")
		notice.text = notice:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
		notice.text:SetAllPoints()
		local fade = notice:CreateAnimationGroup()
		local out = fade:CreateAnimation("Alpha")
		out:SetFromAlpha(1)
		out:SetToAlpha(0)
		out:SetStartDelay(4)
		out:SetDuration(1)
		fade:SetScript("OnFinished", function() notice:Hide() end)
		notice.fade = fade
	end
	notice.text:SetText(text)
	notice:Show()
	notice.fade:Stop()
	notice.fade:Play()
end

-- A press looks like Blizzard's: the button drops by PRESS_DROP under its pushed
-- art, done from secure code so it works in a fight. A watch holds `center` (a
-- protected point on the bar) and `button<i>`/`cover<i>` for each button.
CB.PRESS = ([[
	local i = ...
	local button, cover = self:GetFrameRef("button" .. i), self:GetFrameRef("cover" .. i)
	if cover:IsShown() then return end
	cover:Show()
	local point, _, relativePoint, x, y = button:GetPoint(1)
	button:ClearAllPoints()
	button:SetPoint(point, self:GetFrameRef("center"), relativePoint, x, y - %d)
]]):format(CB.PRESS_DROP)

CB.RELEASE = ([[
	local i = ...
	local button, cover = self:GetFrameRef("button" .. i), self:GetFrameRef("cover" .. i)
	if not cover:IsShown() then return end
	cover:Hide()
	local point, _, relativePoint, x, y = button:GetPoint(1)
	button:ClearAllPoints()
	button:SetPoint(point, self:GetFrameRef("center"), relativePoint, x, y + %d)
]]):format(CB.PRESS_DROP)

-- Blizzard's pushed art over a button, shown by the secure press.
function CB.Cover(shown)
	local cover = CreateFrame("Frame", nil, shown, "SecureHandlerBaseTemplate")
	cover:SetFrameLevel(shown:GetFrameLevel() + 5)
	cover:SetAllPoints()
	local art = cover:CreateTexture(nil, "OVERLAY")
	art:SetAllPoints()
	art:SetAtlas(shown.PushedTexture:GetAtlas())
	cover:Hide()
	return cover
end

-- A watch for the press look on `bar`. Secure code may anchor only to an explicitly
-- protected frame, and the bar is protected only through its buttons: `center`
-- marks the bar's centre.
function CB.Watch(name, parent, bar)
	local watch = CreateFrame("Frame", name, parent, "SecureHandlerBaseTemplate")
	watch:SetSize(1, 1)
	watch:SetPoint("CENTER")
	local center = CreateFrame("Frame", nil, bar, "SecureHandlerBaseTemplate")
	center:SetSize(1, 1)
	center:SetPoint("CENTER")
	watch:SetFrameRef("center", center)
	watch:SetAttribute("cb-press", CB.PRESS)
	watch:SetAttribute("cb-release", CB.RELEASE)
	return watch, center
end

-- A child of Blizzard's own L2+R2 prompt, so it is shown exactly when theirs is.
function CB.Prompt(template, keys, under, pageUnit)
	local prompt = CreateFrame("Frame", nil, pageUnit.CenteredIcons, template)
	for i, key in ipairs(keys) do prompt:SetPromptInputIconKey(i, key) end
	prompt:SetUseDropShadow(true)
	prompt:RefreshInputPromptSize()
	prompt:SetPoint("CENTER", under, "CENTER", 0, CB.PROMPT_Y)
	return prompt
end

-- Sized and placed against the bottom bar, as Blizzard's own bars are.
function CB.Put(bars, bar, x, y)
	local bottom = bars.bottomBar
	local scale = bottom:GetEffectiveScale()
	bar:SetScale(scale / bar:GetParent():GetEffectiveScale())
	bar:ClearAllPoints()
	bar:SetPoint("CENTER", bottom, "CENTER", x, y)
end

-- Blizzard's bind screen (GamepadActionBarEditFrame) knows only its own slots: while
-- it is binding, what it holds is put in one of ours the way it places its own
-- (AssignActionToGamepadStandardSlot). Its state is only read; it stays open,
-- since closing it from here would taint it.
function CB.PlaceHeld(edit, slot, where)
	local name = edit.BindingInfoFrame.ActionName:GetText() or "It"
	ClearCursor()
	local ok = pcall(edit.pickupFunc, unpack(edit.pickupParams))
	if not ok or not GetCursorInfo() then
		ClearCursor()
		return CB.Say(("Could not pick up %s to bind it."):format(name))
	end
	PlaceAction(slot)
	local replaced = GetCursorInfo() ~= nil
	ClearCursor()
	CB.Say(("%s is on %s%s. Circle closes the bind screen."):format(name, where, replaced and ", replacing what was there" or ""))
end

function CB.Binding(edit)
	return edit.activeMode == "BIND_ACTION" and not InCombatLockdown() and not GamepadRadial:IsShown()
end
