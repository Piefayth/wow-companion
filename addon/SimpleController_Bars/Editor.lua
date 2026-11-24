-- Blizzard's bind screen and Edit Action Bar, extended to our bars (the player,
-- 2026-11-23). Blizzard's editor edits only its own slots, and its state is never ours
-- to write (it taints, and A and B die), so while it is open ours show greyed there and
-- a prompt of ours beside its footer offers bare Square, which its editor leaves free
-- (no trigger: the top bar, whose face buttons bind nothing); Bind in the spellbook is
-- Square too, so binding to ours is Square twice. That key is bound for the moment to
-- the Blizzard button behind the editor's own Back prompt: a real press of it, so the
-- editor closes itself, untainted, and ours opens in its place, holding what it held.
--
-- Ours is the same screen, made of the same parts on frames of ours: the shade, the
-- info box (its border, title box and Blizzard's own words), Blizzard's bar template
-- for every bar (theirs of play and ours, each where it is in play, the one the
-- triggers or a chord pick grown and lit), the controller's focus taken off the window
-- under it. Binding: a press puts the spell there and the screen closes. Editing: a
-- press picks up, the next puts down (what was there is then held, as Blizzard's
-- does), Square unbinds what is held, Circle puts it back or closes. An extra button's
-- own key is its slot. Out of combat only, as Blizzard's.
--
-- Nothing of Blizzard's is written or called: a plain frame of ours takes the pad's
-- buttons while open (enabled once out of combat, as the controller keyboard's
-- catcher); the bars of play are only read (their slots and places); spells move on the
-- game's cursor (PickupAction, PlaceAction), as Blizzard's editor moves them.
local _, CB = ...

local HAND_OVER = "PAD3"
local BACK_BUTTON = "InputFunctionBindingButton_PAD2" -- Blizzard's button behind its editor's Back prompt
local L, R = "PADLTRIGGER", "PADRTRIGGER"
local CANCEL_KEY, UNBIND_KEY = "PAD2", "PAD3"

-- the screen: Blizzard's shade (ActionBarEditFrame.xml) over everything under it
local screen = CreateFrame("Frame", nil, UIParent)
screen:SetFrameStrata("HIGH")
screen:SetAllPoints()
screen:Hide()
CB.Lift(screen)
local shade = screen:CreateTexture(nil, "BACKGROUND")
shade:SetPoint("TOPLEFT", -6, 6)
shade:SetPoint("BOTTOMRIGHT", 6, -6)
shade:SetColorTexture(0, 0, 0, 0.75)

-- Blizzard's info box: a dialog border, a glowing title box on its top edge, its
-- instruction under it (GamepadActionBarEdit*InfoFrameTemplate)
local function infoBox(height, title, instruction)
	local box = CreateFrame("Frame", nil, screen)
	box:SetFrameStrata("DIALOG")
	box:SetSize(485, height)
	box:SetPoint("CENTER", 0, 75)
	CreateFrame("Frame", nil, box, "DialogBorderTemplate"):SetAllPoints()
	local glow = CreateFrame("Frame", nil, box, "DialogFrameGlowTemplate")
	glow:SetPoint("TOPLEFT", -6, 6)
	glow:SetPoint("BOTTOMRIGHT", 6, -6)
	local titleBox = CreateFrame("Frame", nil, box)
	titleBox:SetFrameStrata("DIALOG")
	titleBox:SetFrameLevel(box:GetFrameLevel() + 5)
	titleBox:SetPoint("CENTER", box, "TOP", 0, -7)
	CreateFrame("Frame", nil, titleBox, "DialogBorderDarkTemplate"):SetAllPoints()
	local titleGlow = CreateFrame("Frame", nil, titleBox, "DialogFrameGlowTemplate")
	titleGlow:SetPoint("TOPLEFT", -6, 6)
	titleGlow:SetPoint("BOTTOMRIGHT", 6, -6)
	local titleText = titleBox:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge2")
	titleText:SetPoint("CENTER")
	titleText:SetText(title)
	titleBox:SetSize(titleText:GetWidth() + 60, titleText:GetHeight() + 34)
	local text = box:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	text:SetPoint("TOP", 0, -50)
	text:SetText(instruction)
	return box
end

-- Blizzard's footer (InputLegendPromptGroup.lua): its backing box, one prompt per entry
local PAD, GAP = 10, 15
local function legend(parent)
	local frame = CreateFrame("Frame", nil, parent)
	frame:SetFrameStrata("DIALOG")
	local slot = frame:CreateTexture(nil, "BACKGROUND")
	slot:SetAtlas("gamepad-footer-slot-bg")
	slot:SetAllPoints()
	local border = frame:CreateTexture(nil, "BORDER")
	border:SetAtlas("gamepad-footer-slot-frameneutral")
	border:SetAllPoints()
	local prompts = {}
	-- entries: { { key, label }, ... }
	function frame.Set(entries)
		local x = PAD
		for i, entry in ipairs(entries) do
			local prompt = prompts[i] or CreateFrame("Frame", nil, frame, "InputPromptOneIconWithTextTemplate")
			prompts[i] = prompt
			prompt:SetPromptInputIconKey(1, entry[1])
			prompt:SetPromptText(entry[2])
			prompt:EnablePrompt()
			prompt:Show()
			prompt:ClearAllPoints()
			prompt:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -PAD)
			x = x + prompt:GetWidth() + GAP
		end
		for i = #entries + 1, #prompts do prompts[i]:Hide() end
		frame:SetSize(x - GAP + PAD, 24 + 2 * PAD)
	end
	return frame
end
local bindBox = infoBox(180, GAMEPAD_EDIT_FRAME_BIND_INFO_FRAME_TITLE, GAMEPAD_EDIT_FRAME_BIND_INFO_FRAME_BIND_INSTRUCTION)
local actionName = bindBox:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge2")
actionName:SetPoint("CENTER", 0, -5)
local actionIcon = bindBox:CreateTexture(nil, "ARTWORK")
actionIcon:SetSize(40, 40)
actionIcon:SetPoint("TOP", actionName, "BOTTOM", 0, -10)
local editBox = infoBox(110, GAMEPAD_EDIT_FRAME_EDIT_ACTION_BARS_INFO_FRAME_TITLE,
	GAMEPAD_EDIT_FRAME_EDIT_ACTION_BARS_INFO_FRAME_PICKUP_INSTRUCTION)
-- ours, under whichever box shows, where Blizzard's footer is
local footer = legend(screen)

-- Blizzard's lit look on a bar: its focus background, sparkles and each button's glow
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

-- The main bar's face buttons bind nothing (interact, inspect, back, jump): drawn as
-- Blizzard's editor draws them (SetupNonBindableActionArt), on our copy of it.
local function nonBindable(bar)
	local right = bar.Right
	local art = {
		{ right.ActionButton1, nil, 0 },
		{ right.ActionButton2, "crosshair_inspect_32", 3 },
		{ right.ActionButton3, "128-redbutton-exit", 6 },
		{ right.ActionButton4, "gamepad-ability-icon-jump", 0 },
	}
	for _, each in ipairs(art) do
		local button, atlas, grow = each[1], each[2], each[3]
		local icon = button.SpecialActionIcon
		if atlas then icon:SetAtlas(atlas) end
		if grow > 0 then
			icon:ClearAllPoints()
			icon:SetPoint("TOPLEFT", button, "TOPLEFT", -grow, grow)
			icon:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", grow, -grow)
		end
		button.icon:SetAlpha(0)
		icon:Show()
		icon:SetDesaturation(1)
		button.PermaboundOverlay:Show()
	end
end

-- A bar as Blizzard's editor shows one: small at rest, grown and lit while picked, the
-- buttons that pick it under it, as in play (none for the top bar).
local PROMPTS = { "InputPromptOneIconTemplate", "InputPromptTwoIconTemplate", "InputPromptThreeIconTemplate" }
local function barPair(keys)
	local pair = {}
	for _, layout in ipairs({ "small", "big" }) do
		local bar = CB.InBox(CreateFrame("Frame", nil, screen, "GamepadActionBarTemplate"), screen)
		if layout == "small" then bar:CollapseActionButtons() else bar:ExpandActionButtons() end
		bar:HideButtonIcons()
		bar:Show()
		pair[layout] = bar
	end
	glow(pair.big, true)
	if #keys > 0 then pair.prompt = CB.Prompt(PROMPTS[#keys], keys, pair.big, screen) end
	return pair
end
-- its slots (nil: no slot there, the top bar's face buttons) and where it is in play
local function setPair(pair, slots, small, big)
	for layout, anchor in pairs({ small = small, big = big }) do
		local bar = pair[layout]
		for i, button in ipairs(bar.actionButtons) do
			local slot = slots[i]
			if slot then
				button:SetAttribute("action", slot)
				button:SetID(slot)
				button:UpdateAction()
			end
		end
		bar:SetScale(anchor:GetEffectiveScale() / screen:GetEffectiveScale())
		bar:ClearAllPoints()
		bar:SetPoint("CENTER", anchor, "CENTER")
	end
end

-- Every bar: Blizzard's of play (top, L2, R2 or the form's, L2 + R2), our chords, the
-- extras (their own keys). Built once, set again at each opening.
local entries, extrasCopy, extraSlot
local function build()
	if entries then return end
	entries = {}
	for _, keys in ipairs({ {}, { L }, { R }, { L, R } }) do entries[#entries + 1] = { pair = barPair(keys), keys = keys } end
	nonBindable(entries[1].pair.small)
	nonBindable(entries[1].pair.big)
	for _, row in ipairs(CB.editable) do
		if row.extras then
			extrasCopy = { row = row, copy = row.copy(screen) }
		else
			entries[#entries + 1] = { pair = barPair(row.keys), row = row, keys = row.keys }
		end
	end
end
local function setAll()
	local played = GamepadMainActionBarFrame.PageUnit.actionBars
	local right = played.stanceBar:IsShown() and played.stanceBar or played.rightBar
	local blizzard = { { played.topBar, 4 }, { played.leftBar, 8 }, { right, 8 }, { played.bottomBar, 8 } }
	for n, bar in ipairs(blizzard) do
		local entry, slots = entries[n], {}
		for i = 1, bar[2] do
			local button = bar[1].actionButtons[i]
			local slot = button.action or button:GetAttribute("action")
			if type(slot) == "number" and slot > 0 then slots[i] = slot end
		end
		entry.slots = slots
		setPair(entry.pair, slots, bar[1], bar[1])
	end
	for _, entry in ipairs(entries) do
		if entry.row then
			entry.slots = {}
			for i = 1, 8 do entry.slots[i] = entry.row.first + i - 1 end
			setPair(entry.pair, entry.slots, entry.row.small, entry.row.big)
		end
	end
	extraSlot = {}
	if extrasCopy then
		local copy, row = extrasCopy.copy, extrasCopy.row
		copy.bar:SetScale(row.bar:GetEffectiveScale() / screen:GetEffectiveScale())
		copy.bar:ClearAllPoints()
		copy.bar:SetPoint("CENTER", row.bar, "CENTER")
		for i, key in pairs(row.keys()) do
			if not key:find("-") then extraSlot[key] = row.first + i - 1 end
		end
	end
end

-- "bind" or "edit"; what is being bound; the slot what is held came from; the bar
-- picked; the window left
local mode, binding, from, lit, left
local catcher = CreateFrame("Frame", nil, UIParent)
catcher:SetFrameStrata("TOOLTIP")
catcher:SetSize(1, 1)
catcher:SetPoint("CENTER")
catcher:Hide()

local function holding() return GetCursorInfo() ~= nil end

local function draw()
	for _, entry in ipairs(entries) do
		entry.pair.big:SetShown(entry == lit)
		entry.pair.small:SetShown(entry ~= lit)
		local prompt = entry.pair.prompt
		if prompt then
			prompt:SetShown(CB.ShowPrompts())
			if entry == lit then prompt:SetFocused() else prompt:SetPressable() end
		end
	end
	local showBind = mode == "bind" or holding()
	bindBox:SetShown(showBind)
	editBox:SetShown(not showBind)
	GameTooltip:Hide()
	if showBind then
		-- binding: what the bind screen brought, as Blizzard's, picked up only to place it;
		-- editing: what the cursor holds
		local kind, a, c
		if binding then
			kind, a, c = binding.kind, binding.a, binding.c
		else
			kind, a, _, c = GetCursorInfo()
		end
		local name, icon
		if kind == "spell" then
			name, icon = C_Spell.GetSpellName(c or a), C_Spell.GetSpellTexture(c or a)
			GameTooltip:SetOwner(bindBox, "ANCHOR_NONE")
			GameTooltip:SetPoint("LEFT", bindBox, "RIGHT", 10, 0)
			GameTooltip:SetSpellByID(c or a)
		elseif kind == "item" then
			name, icon = C_Item.GetItemNameByID(a), C_Item.GetItemIconByID(a)
		elseif kind == "macro" then
			name, icon = GetMacroInfo(a)
		end
		actionName:SetText(name or "")
		actionIcon:SetTexture(icon)
	end
	-- Blizzard's own footer words (its editor's prompted bindings)
	footer:ClearAllPoints()
	footer:SetPoint("TOPLEFT", showBind and bindBox or editBox, "BOTTOMLEFT")
	if mode == "edit" and holding() then
		footer.Set({ { UNBIND_KEY, FRAME_ACTION_UNBIND }, { CANCEL_KEY, FRAME_ACTION_CANCEL } })
	else
		footer.Set({ { CANCEL_KEY, mode == "bind" and FRAME_ACTION_BACK or FRAME_ACTION_CANCEL } })
	end
end

-- The bars of play go while ours is open, as Blizzard's editor hides them: ours made
-- transparent (our frames), Blizzard's held invisible by an alpha animation of ours
-- aimed at its bar frame, nothing of its set.
local hidden
local function hidePlay(on)
	local played = GamepadMainActionBarFrame
	if not hidden then
		hidden = screen:CreateAnimationGroup()
		hidden:SetLooping("REPEAT")
		local hold = hidden:CreateAnimation("Alpha")
		hold:SetTarget(played)
		hold:SetFromAlpha(0)
		hold:SetToAlpha(0)
		hold:SetDuration(1)
	end
	if on then hidden:Play() else hidden:Stop() end
	CB.Mirror(played.PageUnit):SetAlpha(on and 0 or 1)
end

local function close()
	if mode == "edit" and holding() and from and not HasAction(from) then PlaceAction(from) end
	ClearCursor()
	mode, binding, from, lit = nil, nil, nil, nil
	catcher:Hide()
	screen:Hide()
	hidePlay(false)
	GameTooltip:Hide()
	CB.ReturnFocus(left)
	left = nil
end

-- a slot pressed
local function act(slot)
	if mode == "bind" then
		ClearCursor()
		if pcall(binding.func, unpack(binding.params)) then PlaceAction(slot) end
		return close()
	end
	if holding() then
		PlaceAction(slot)
		from = holding() and slot or nil
	elseif HasAction(slot) then
		PickupAction(slot)
		from = slot
	end
	draw()
end

local catching = false
CB.AfterCombat(function()
	catcher:SetScript("OnGamePadButtonDown", function(_, key)
		if InCombatLockdown() then return end
		if extraSlot[key] then return act(extraSlot[key]) end
		local index = tIndexOf(CB.KEYS, key)
		if index and lit and lit.slots[index] then return act(lit.slots[index]) end
		if key == UNBIND_KEY and mode == "edit" and holding() then
			ClearCursor()
			from = nil
			draw()
		elseif key == CANCEL_KEY then
			if mode == "edit" and holding() then
				if from and not HasAction(from) then PlaceAction(from) end
				ClearCursor()
				from = nil
				draw()
			else
				close()
			end
		end
	end)
	catcher:SetPropagateKeyboardInput(false)
	catcher:EnableGamePadButton(true)
	catching = true
end)
-- the bar follows the buttons held, as Blizzard's editor does
catcher:SetScript("OnUpdate", function()
	local now = CB.ChordForKeys(entries, IsKeyDown)
	if now ~= lit then
		lit = now
		draw()
	end
end)
-- a fight closes it, while its first moment still takes our calls
local fight = CreateFrame("Frame")
fight:RegisterEvent("PLAYER_REGEN_DISABLED")
fight:SetScript("OnEvent", function() if mode then close() end end)

-- `bringing`: what Blizzard's bind screen was binding, { func, params }; nil: editing
local function start(bringing)
	if InCombatLockdown() or not catching then return end
	build()
	setAll()
	ClearCursor()
	binding = nil
	if bringing then
		-- what it is, for the box; off the cursor again until a slot is pressed: the
		-- cursor is cleared under us as the window under it leaves the focus
		if not (pcall(bringing.func, unpack(bringing.params)) and holding()) then return ClearCursor() end
		local kind, a, _, c = GetCursorInfo()
		binding = { func = bringing.func, params = bringing.params, kind = kind, a = a, c = c }
		ClearCursor()
	end
	mode, from, lit = bringing and "bind" or "edit", nil, nil
	left = CB.LeaveFocus()
	hidePlay(true)
	screen:Show()
	catcher:Show()
	draw()
end

-- The extension key, while Blizzard's bind screen or Edit Action Bar is open (picking,
-- not holding: its Back then undoes). It closes Blizzard's through its Back and opens
-- ours, in the same mode.
-- its prompt: Blizzard's footer look, at the other end of its info box from its own
local notice = legend(UIParent)
notice:Hide()
local owner = CreateFrame("Frame")
local armed, bringing, handing, wasDown = false, nil, nil, false
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
	local edit = GamepadActionBarEditFrame
	local shown = edit ~= nil and edit:IsShown()
	local editing = shown and edit.activeMode
	-- bare: with a trigger or shoulder held, Square is a slot of Blizzard's bars
	local bare = true
	for _, key in ipairs(CB.CHORD_KEYS) do bare = bare and not IsKeyDown(key) end
	local down = IsKeyDown(HAND_OVER)
	if down and not wasDown and armed and bare then handing = { bringing = bringing } end
	wasDown = down
	if handing and not shown then
		start(handing.bringing)
		handing = nil
	end
	local want = (editing == "BIND_ACTION" or editing == "SELECT_ACTION_TO_PICKUP") and not InCombatLockdown()
		and _G[BACK_BUTTON] ~= nil and #CB.editable > 0
	if want ~= armed then
		ClearOverrideBindings(owner)
		if want then
			SetOverrideBindingClick(owner, true, HAND_OVER, BACK_BUTTON)
			notice.Set({ { HAND_OVER, "Simple Controller" } })
			notice:ClearAllPoints()
			notice:SetPoint("TOPRIGHT", editing == "BIND_ACTION" and edit.BindingInfoFrame or edit.EditActionBarsInfoFrame, "BOTTOMRIGHT")
		end
		notice:SetShown(want)
		armed = want
	end
	bringing = armed and editing == "BIND_ACTION" and edit.pickupFunc
		and { func = edit.pickupFunc, params = edit.pickupParams or {} } or nil
end)
