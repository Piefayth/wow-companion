-- The chord bars, the suite's own in Blizzard's look (SimpleController.ActionBar): up to
-- ten, each on a chord the player holds (Model.lua), in any order or in its own. Each is a
-- setting (Settings.lua), applied at the next reload.
--
-- Secure code is never told a button went down (docs/proposals/ordered-chords.md); it is
-- told Blizzard's bars and their button prompts showing and hiding, which the shoulders
-- and triggers do, and the bars' starters (a paddle, a stick click) are bound to buttons
-- of ours, from the chord held on the settings page, never a Keybindings entry. Each of those, and each press, runs the keeper (CB.HEAR): it reads what is
-- held, keeps the order it went down (Keys.lua's Step), and has the eight keys while
-- what is held is part of a bar's chord. Each key's button picks the bar that order
-- fires (Keys.lua's Pick): that bar's slot, after an up-click on the hostile bar's cross
-- spends a shoulder's tab-target. None: the button of Blizzard's active bar, as its own
-- press; with a starter held, nothing.
--
-- The bars only display. A Blizzard-template button made by an addon is refused
-- the cast (ADDON_ACTION_FORBIDDEN), so a plain secure button casts. A macro in a
-- chord slot did nothing through that button, from inside the chord's own macro,
-- so its text runs in the chord's macro instead, kept current out of combat.
--
-- Which bar a chord fires shows by size: ours is big and the trigger's own bar small, and
-- under every bar its chord's buttons light as they are pressed in a way it may go on to.
-- Sizes are protected in a fight and a shoulder pressed second gives secure code no
-- event, so everything is an animation, which the game plays on protected frames. Ours
-- is two real bars, Blizzard's collapsed and expanded layouts, one hidden by alpha at a
-- time (scaling our buttons flashed oversized); theirs is moved to the collapsed layout.
-- A bar with L1 and not R1 sits left of the bottom bar, R1 and not L1 right, small at
-- rest: the first beside it, the rest outward of it, stacked up (above the first is
-- Blizzard's own trigger bar); any other in a row over Blizzard's bars.
-- With Blizzard's Compact on (Edit Mode, its controller bars) only the bar the held chord
-- fires shows, where Blizzard shows its one: ours hide at rest, and a held chord's shows
-- big over Blizzard's bars, which are held invisible while it is held.
-- A chord with a shoulder is not targeting: the game's targeting mode is off while one is
-- held, and the fade Blizzard gives the other bars during targeting is held off the same way.
--
-- L1+L2 and R1+R2 take over Blizzard's class button they open (a `flyout`): its
-- flyout opens from its own OnUpdate while the chord is held, so a state driver keeps
-- that button hidden.
local _, CB = ...

local CONSUME = "GamepadMainActionBarFramePageUnitHostileTargetingActionBarActionButton8"
-- each shoulder's targeting bar, which Blizzard shows as it goes down
local TARGETING = { PADLSHOULDER = "friendlyTargetingBar", PADRSHOULDER = "hostileTargetingBar" }
local SIDES = { { tag = "L", dir = -1 }, { tag = "R", dir = 1 }, { tag = "above" } }
-- Half an expanded bar's width twice: ours and the bottom bar never touch.
local BESIDE_BOTTOM = 270
local BELOW_LEFT = 88
local GAP = 8 -- between bars on one side
local LIT_BARS = { "leftBar", "rightBar", "stanceBar", "bottomBar" }

-- Each button's place in the pad's state (its buttons from 1; ButtonBindingToIndex
-- counts from 0), the mapped layout every pad shares.
local INDEX = {}
local function indexOf(key)
	if INDEX[key] == nil then
		local index = C_GamePad.ButtonBindingToIndex(key)
		INDEX[key] = index and index + 1 or false
	end
	return INDEX[key] or nil
end
-- A chord's press look, on its big bar.
local function buildWatch(chord)
	local watch = CB.Watch(nil, chord.face.bar, chord.face.bar)
	for i, shown in ipairs(chord.face.bar.actionButtons) do
		watch:SetFrameRef("button" .. i, shown)
		watch:SetFrameRef("cover" .. i, CB.Cover(shown))
	end
	chord.watch = watch
end

-- With a shoulder in it, a chord's cast first spends that shoulder's tab-target.
local function hasShoulder(chord) return tContains(chord.keys, "PADLSHOULDER") or tContains(chord.keys, "PADRSHOULDER") end
local function consume(chord)
	return hasShoulder(chord) and ("/click %s LeftButton\n"):format(CONSUME) or ""
end

-- The button that casts a chord's slot for key i, made once.
local function castFor(chord, i)
	local name = ("SimpleControllerBarsCast%s%d"):format(chord.setting, i)
	if not _G[name] then
		local cast = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
		cast:RegisterForClicks("AnyDown")
		cast:SetAttribute("useOnKeyDown", true)
		cast:SetAttribute("type", "action")
		cast:SetAttribute("action", chord.first + i - 1)
	end
	return name
end

-- The keeper and its eight buttons, one per key, each picking among `all`, every bar on,
-- in `order` (SimpleController.Order); with none, the button of the active one of
-- Blizzard's bars. Run again as each of Blizzard's bars or its prompts shows or hides,
-- and by each starter's button: its own edges, never the pad's state, which may not have
-- caught up. The starters are bound by `owner`, written from the chords set (the
-- player's choice: no Keybindings entry); non-priority, as the extra buttons are, to win
-- over the gamepad's own hold on a button (L3's auto run).
local function buildKeeper(all, order, bars, owner)
	local blizzard, friendly = {}, nil
	for _, bar in pairs(bars) do
		if bar.actionButtons and bar.actionButtons[8] then
			blizzard[#blizzard + 1] = bar
			if bar == bars.friendlyTargetingBar then friendly = #blizzard end
		end
	end
	local keeper = CreateFrame("Frame", "SimpleControllerBarsKeeper", UIParent, "SecureHandlerBaseTemplate")
	for name, value in pairs(order.attrs) do keeper:SetAttribute(name, value) end
	keeper:SetAttribute("cb-kinds", order.kinds)
	keeper:SetAttribute("cb-mode", CB.Mode())
	keeper:SetAttribute("cb-step", SimpleController.STEP)
	keeper:SetAttribute("cb-pick", SimpleController.PICK)
	keeper:SetAttribute("cb-hear", CB.HEAR)
	for k, key in ipairs(order.keys) do
		keeper:SetAttribute("cb-index" .. k, indexOf(key))
		if TARGETING[key] then keeper:SetFrameRef("shows" .. k, bars[TARGETING[key]]) end
	end
	for n, chord in ipairs(all) do keeper:SetFrameRef("watch" .. n, chord.watch) end
	local bind = { "self:ClearBindings()" }
	local fires = {}
	for i, key in ipairs(CB.KEYS) do
		local name = "SimpleControllerBarsFire" .. i
		local fire = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
		fire:RegisterForClicks("AnyDown", "AnyUp")
		fire:SetAttribute("useOnKeyDown", true)
		fire:SetAttribute("type", "macro")
		fire:SetFrameRef("keys", keeper)
		-- L1's friendly bar and the line that spends its tab-target, for a group cursor
		fire:SetAttribute("cb-friendly", friendly)
		fire:SetAttribute("cb-consume", "/click " .. CONSUME .. " LeftButton")
		for b, bar in ipairs(blizzard) do
			fire:SetFrameRef("bar" .. b, bar)
			fire:SetFrameRef("pass" .. b, bar.actionButtons[i])
		end
		for n, chord in ipairs(all) do
			fire:SetAttribute("cb-chord" .. n, consume(chord) .. ("/click %s LeftButton 1"):format(castFor(chord, i)))
			fire:SetAttribute("cb-slot" .. n, chord.first + i - 1)
			fire:SetFrameRef("watch" .. n, chord.watch)
		end
		-- the tap timer of a slot given a tap and a hold (API.lua, CB.FireSnippet): shown at
		-- the press, it hides itself after the tap's time; still shown at the release: a tap
		local tap = CreateFrame("Frame", name .. "Tap", UIParent, "SecureHandlerBaseTemplate")
		tap:SetSize(1, 1)
		tap:SetPoint("BOTTOMLEFT")
		tap:Hide()
		fire:SetFrameRef("tap", tap)
		SecureHandlerWrapScript(fire, "OnClick", keeper, CB.FireSnippet(i, #blizzard))
		fires[i] = fire
		bind[#bind + 1] = ("self:SetBindingClick(true, %q, %q, 'LeftButton')"):format(key, name)
	end
	keeper:SetAttribute("cb-bind", table.concat(bind, "\n"))
	keeper:SetAttribute("cb-free", ([[
		self:ClearBindings()
		for n = 1, %d do
			local watch = self:GetFrameRef("watch" .. n)
			for i = 1, 8 do watch:RunAttribute("cb-release", i) end
		end
	]]):format(#all))
	-- Blizzard's bars and their prompts (one per bar: its prompts show and hide together)
	local function hears(frame)
		local proxy = CreateFrame("Frame", nil, frame, "SecureHandlerBaseTemplate")
		proxy:SetFrameRef("keys", keeper)
		for _, script in ipairs({ "OnShow", "OnHide" }) do
			SecureHandlerWrapScript(proxy, script, proxy, [[ self:GetFrameRef("keys"):RunAttribute("cb-hear") ]])
		end
	end
	for _, bar in pairs(bars) do
		hears(bar)
		local icon = bar.Left and bar.Left.ActionButton1 and bar.Left.ActionButton1.ButtonIcon
		if icon then hears(icon) end
	end
	for k, key in ipairs(order.keys) do
		if order.kinds:sub(k, k) == "o" then
			local button = CreateFrame("Button", "SimpleControllerBarsStart" .. key, UIParent, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
			button:RegisterForClicks("AnyDown", "AnyUp")
			button:SetFrameRef("keys", keeper)
			SecureHandlerWrapScript(button, "OnClick", button, ([[
				local keys = self:GetFrameRef("keys")
				keys:SetAttribute("cb-held%d", down and true or nil)
				keys:RunAttribute("cb-hear")
				return false
			]]):format(k))
			SetOverrideBindingClick(owner, false, key, button:GetName(), "LeftButton")
			-- bound in Keybindings since the chord was set: the bar wins (the extra buttons
			-- leave it out, CB.IsStarter), and the player is told
			local action = GetBindingAction(key)
			if action ~= "" then
				local starts
				for _, chord in ipairs(all) do starts = starts or (tContains(chord.keys, key) and chord) end
				CB.Say(("%s is bound to %s in Keybindings, but it starts %s: it does only that."):format(
					GetBindingText(key), CB.BindingName(action), CB.RowName(starts)))
			end
		end
	end
	return keeper, fires
end

-- A macro's text, for the press that runs it: a macro in a slot does nothing through
-- that slot's button clicked from a macro, ours or Blizzard's. Each bar's slot's, and
-- every macro slot's (cb-slotmacro<slot>) for Blizzard's buttons, whose slots page.
local macroSlots = {}
local function syncMacros(fires, all)
	local bodies = {}
	for slot = 1, 1024 do
		if GetActionInfo(slot) == "macro" then bodies[slot] = GetMacroBody(GetActionText(slot)) end
	end
	for i, fire in ipairs(fires) do
		for n, chord in ipairs(all) do
			local body = bodies[chord.first + i - 1]
			fire:SetAttribute("cb-macro" .. n, body and consume(chord) .. body or nil)
		end
		-- presses other addons set (API.lua): true is what the slot casts on its own
		for n, chord in ipairs(all) do
			local slot = chord.first + i - 1
			local press = CB.PressFor(slot)
			local own = bodies[slot] and consume(chord) .. bodies[slot] or fire:GetAttribute("cb-chord" .. n)
			local function text(v)
				if v == true then return own elseif v then return consume(chord) .. v end
			end
			fire:SetAttribute("cb-xon" .. n, press and true or nil)
			fire:SetAttribute("cb-xtime" .. n, press and (press.time or 0.25) or nil)
			fire:SetAttribute("cb-xdown" .. n, press and text(press.down) or nil)
			fire:SetAttribute("cb-xtap" .. n, press and text(press.tap) or nil)
			fire:SetAttribute("cb-xhold" .. n, press and text(press.hold) or nil)
		end
		for slot in pairs(macroSlots) do
			if not bodies[slot] then fire:SetAttribute("cb-slotmacro" .. slot, nil) end
		end
		for slot, body in pairs(bodies) do fire:SetAttribute("cb-slotmacro" .. slot, body) end
	end
	macroSlots = bodies
end

-- The bars by where they sit (SIDES), each side's in the bars' order.
local function bySide(all)
	local out = {}
	for _, side in ipairs(SIDES) do out[#out + 1] = { tag = side.tag, dir = side.dir, chords = {} } end
	for _, chord in ipairs(all) do
		local tag = CB.Side(chord.keys) or "above"
		for _, side in ipairs(out) do
			if side.tag == tag then side.chords[#side.chords + 1] = chord end
		end
	end
	return out
end

-- faces(chord): that bar's two on this page unit, put on its side (bySide): left or
-- right of the bottom bar, the first beside it and the rest outward, stacked up; the
-- others in a row over Blizzard's bars.
local ABOVE = 210
-- `spread`: as with Compact off whatever it is (Blizzard's editor, whose bars never use it).
local function place(bars, sides, faces, spread)
	local _, by = bars.bottomBar:GetCenter()
	local _, ly = bars.leftBar:GetCenter()
	if not by or not ly then return false end
	local y = ly * bars.leftBar:GetEffectiveScale() / bars.bottomBar:GetEffectiveScale() - by - BELOW_LEFT
	local compact = not spread and CB.Compact()
	for _, side in ipairs(sides) do
		for n, chord in ipairs(side.chords) do
			local face = faces(chord)
			local width, height = face.small:GetWidth() + GAP, face.small:GetHeight() + GAP
			local x, up
			if compact then
				x, up = 0, 0
			elseif not side.dir then
				x, up = (n - (#side.chords + 1) / 2) * width, ABOVE
			else
				x, up = side.dir * (BESIDE_BOTTOM + (n > 1 and width or 0)), math.max(0, n - 2) * height
			end
			for _, bar in ipairs({ face.small, face.bar }) do
				if compact then CB.Put(bars, bar, 0, 0) else CB.Put(bars, bar, x, y + up, chord) end
			end
			-- prompts on the held bar only, as Blizzard's (ShowHighlight): never on one at
			-- rest, nor on the editor's greyed copies (one bar for both)
			if face.bar ~= face.small then CB.ButtonIcons(face.bar) end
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
-- it in its glowing focused state (modifierIcon), and the focus frames and sparkles
-- of its editor's look (Blizzard_GamepadActionBars/ActionBarFocusFX.lua). While our
-- chord is held they are held invisible by animations of ours (a frame's alpha, over
-- the animations Blizzard plays on what is in it).
local function glowParts(bar)
	local parts = { bar.EditModeFocusBackground, bar.modifierIcon }
	for _, half in ipairs({ bar.Left, bar.Right }) do
		if half and half.EditModeFocusParticlesSingle then parts[#parts + 1] = half.EditModeFocusParticlesSingle end
	end
	return parts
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

local function playAll(groups)
	for _, group in ipairs(groups) do group:Play() end
end

local function stopAll(groups)
	for _, group in ipairs(groups) do group:Stop() end
end

-- One chord's bar on one page unit: both layouts, and what shrinks whichever of
-- Blizzard's bars is lit while it is held.
local function buildFace(chord, unit, prefix)
	local box = CB.Mirror(unit)
	local face = {
		small = CB.InBox(SimpleController.ActionBar(box, prefix .. "Rest" .. chord.setting, true), box),
		bar = CB.InBox(SimpleController.ActionBar(box, prefix .. chord.setting, true), box),
		shrunk = {},
	}
	for _, bar in ipairs({ face.small, face.bar }) do
		for i, button in ipairs(bar.actionButtons) do button:SetAction(chord.first + i - 1) end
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
	for _, key in ipairs(LIT_BARS) do face.shrunk[key] = collapsed(unit.actionBars[key], layout) end
	face.prompt = CB.Prompt(chord.keys, face.bar, box)
	return face
end

-- Held: big, Blizzard's lit bar shrunk. Otherwise small. `lit`: the chord's buttons
-- under it pressed so far in a way it may go on to (SimpleController.Begun), lit as
-- Blizzard lights its trigger prompt, with its Show Highlight.
local function showFace(face, held, bars, lit)
	-- the chord's buttons under its bar, as Blizzard's trigger prompts are, always; in
	-- Compact only the held one's, as all sit in one place
	face.prompt:SetShown(held or not CB.Compact())
	SimpleController.Glow(face.prompt, CB.Highlight() and (held or lit))
	if held then
		face.prompt:SetFocused()
		face.hideBig:Stop()
		face.hideSmall:Play()
		if CB.Compact() then return end
		for _, key in ipairs(LIT_BARS) do
			if bars[key]:GetFrameLevel() == CB.ACTIVE_LEVEL then
				playAll(face.shrunk[key])
				playAll(hiderOf(bars[key]))
			end
		end
		return
	end
	face.prompt:SetPressable()
	face.hideBig:Play()
	if CB.Compact() then face.hideSmall:Play() else face.hideSmall:Stop() end
	for _, key in ipairs(LIT_BARS) do
		stopAll(face.shrunk[key])
		stopAll(hiderOf(bars[key]))
	end
end

-- Blizzard's bind screen and Edit Action Bar hide the bars of play and draw their own:
-- there ours show greyed beside its copies, for they are edited in our own editor
-- (Simple Controller's), which a key hands over to.
local GREYED = 0.5
local function buildGreyed(edit, sides)
	local unit = edit.PageUnit
	local box = CB.Mirror(unit)
	local faces = {}
	for _, side in ipairs(sides) do
		for _, chord in ipairs(side.chords) do
			local bar = CB.InBox(SimpleController.ActionBar(box), box)
			for i, button in ipairs(bar.actionButtons) do button:SetAction(chord.first + i - 1) end
			bar:CollapseActionButtons()
			bar:HideButtonIcons()
			bar:SetActionButtonsSaturation(1)
			bar:SetAlpha(GREYED)
			bar:Show()
			faces[chord] = { small = bar, bar = bar }
		end
	end
	-- placed as with Compact off, as Blizzard's editor lays its bars (it never uses
	-- Compact), and placed while it is hidden too: our own editor draws each of our bars
	-- where its copy here is, in Compact (in play they all sit in one place)
	local placer = CreateFrame("Frame")
	local function placeAll()
		if unit.actionBars.bottomBar:GetCenter() and place(unit.actionBars, sides, function(chord) return faces[chord] end, true) then
			placer:SetScript("OnUpdate", nil)
		end
	end
	CB.OnRelayout(function() placer:SetScript("OnUpdate", placeAll) end)
	placer:SetScript("OnUpdate", placeAll)
	return faces
end

-- Blizzard's prompts on its bars, held invisible while they are on only for the bars to
-- hear the triggers (CB.Reconcile).
local function buildFade(bars)
	local fades = {}
	for _, bar in pairs(bars) do
		for _, button in ipairs(bar.actionButtons or {}) do
			if button.ButtonIcon then fades[#fades + 1] = heldAlpha(button.ButtonIcon, 0) end
		end
	end
	return function()
		if CB.PromptsHidden() then playAll(fades) else stopAll(fades) end
	end
end

CB.AtLogin(function()
	if not CB.ControllerMode() then
		return CB.Say("Simple Controller: Bars does nothing while Blizzard's controller interface is off (Options > Controls > Controller).")
	end
	local pageUnit = GamepadMainActionBarFrame and GamepadMainActionBarFrame.PageUnit
	if not pageUnit then return end
	local bars = pageUnit.actionBars
	local fade = buildFade(bars)
	CB.OnRelayout(fade)
	-- the editor (Simple Controller's) hides our bars of play while it is open, as it
	-- hides Blizzard's
	SimpleController.OnEditor(function(open) CB.Mirror(pageUnit):SetAlpha(open and 0 or 1) end)
	local all = {}
	for _, row in ipairs(CB.Bars()) do
		local source = CB.Placed(row)
		if source then
			row.first = source.first
			all[#all + 1] = row
		end
	end
	if #all == 0 then return end

	for _, chord in ipairs(all) do
		if chord.flyout and pageUnit[chord.flyout] then RegisterStateDriver(pageUnit[chord.flyout], "visibility", "hide") end
		chord.face = buildFace(chord, pageUnit, "SimpleControllerBars")
		buildWatch(chord)
	end
	local order = SimpleController.Order(all)
	local keeper, fires = buildKeeper(all, order, bars, CreateFrame("Frame"))
	CB.OnGroupCursor(function(frame)
		CB.AfterCombat(function()
			if frame then keeper:SetFrameRef("group", frame)
			else keeper:SetAttribute("frameref-group", nil) end
		end)
	end)
	local sides = bySide(all)
	local function ours(chord) return chord.face end
	place(bars, sides, ours)
	local greyed = GamepadActionBarEditFrame and buildGreyed(GamepadActionBarEditFrame, sides) or {}
	-- in the editor: each bar's keys, order, slots and its bars of play, where it is drawn
	for _, chord in ipairs(all) do
		SimpleController.AddBar({ keys = chord.keys, order = chord.order, first = chord.first, small = chord.face.small, big = chord.face.bar,
			spread = greyed[chord] and greyed[chord].small })
	end
	local shown = {} -- [chord] = how its face shows now, so each change is played once
	CB.OnRelayout(function()
		place(bars, sides, ours)
		shown = {}
	end)
	local function resync() CB.AfterCombat(function() syncMacros(fires, all) end) end
	CB.OnPresses(resync)
	local list = {}
	for _, chord in ipairs(all) do
		for i = 1, #CB.KEYS do list[#list + 1] = chord.first + i - 1 end
	end
	CB.SetSlots(list)
	syncMacros(fires, all)
	local events = CreateFrame("Frame")
	for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "EDIT_MODE_LAYOUTS_UPDATED", "ACTIONBAR_SLOT_CHANGED", "UPDATE_MACROS" }) do
		events:RegisterEvent(event)
	end
	events:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_ENTERING_WORLD" or event == "EDIT_MODE_LAYOUTS_UPDATED" then CB.Relayout() end
		if event ~= "EDIT_MODE_LAYOUTS_UPDATED" then resync() end
	end)

	-- the buttons held as the keeper reads them, read every frame
	local at = {}
	for k, key in ipairs(order.keys) do at[key] = k end
	local function isDown(state)
		return function(key)
			local k = at[key]
			if order.kinds:sub(k, k) == "o" then return keeper:GetAttribute("cb-held" .. k) and true or false end
			local index = indexOf(key)
			return (state and index and state.buttons[index]) or (TARGETING[key] and bars[TARGETING[key]]:IsShown()) or false
		end
	end
	-- with a shoulder's chord held: no targeting, and none of the fade Blizzard gives the
	-- other bars during it; in Compact, Blizzard's bars of play held invisible (each
	-- trigger prompt of theirs is inside its bar, so goes with it)
	local unfaded, gone = {}, {}
	for _, key in ipairs({ "leftBar", "rightBar", "bottomBar", "stanceBar" }) do unfaded[#unfaded + 1] = heldAlpha(bars[key], 1) end
	for _, key in ipairs({ "topBar", "possessBar", "leftBar", "rightBar", "bottomBar", "stanceBar" }) do
		if bars[key] then gone[#gone + 1] = heldAlpha(bars[key], 0) end
	end
	local held
	local function hold(now)
		local was = held
		held = now
		if now and hasShoulder(now) then C_GamepadTargeting.Disable() end
		if now and hasShoulder(now) and not CB.Compact() then playAll(unfaded) else stopAll(unfaded) end
		if CB.Compact() and now then playAll(gone) else stopAll(gone) end
		if was and hasShoulder(was) and not (now and hasShoulder(now)) then
			for key, bar in pairs(TARGETING) do
				if tContains(was.keys, key) and bars[bar]:IsShown() then C_GamepadTargeting.Enable() end
			end
		end
	end
	-- Blizzard's settings change only in Edit Mode, out of a fight: read, never hooked
	local mode = CB.Mode()
	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function()
		if CB.Mode() ~= mode then
			mode = CB.Mode()
			CB.AfterCombat(function() keeper:SetAttribute("cb-mode", mode) end)
			CB.Relayout()
		end
		local now, seq = SimpleController.Pressed(order, keeper:GetAttribute("cb-seq") or "", isDown(C_GamePad.GetDeviceMappedState()), mode)
		if not keeper:GetAttribute("cb-bound") then now = nil end
		if now ~= held then hold(now) end
		for n, chord in ipairs(all) do
			local lit = SimpleController.Begun(order, n, seq)
			local look = chord == now and "held" or ""
			for i = 1, #chord.keys do look = look .. (lit[i] and i or "") end
			if shown[chord] ~= look then
				shown[chord] = look
				showFace(chord.face, chord == now, bars, next(lit) and lit or false)
			end
		end
	end)
end)
