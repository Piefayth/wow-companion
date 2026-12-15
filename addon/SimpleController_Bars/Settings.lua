-- Two entries in Blizzard's Options > AddOns. Simple Controller: Bars: Blizzard's own
-- settings of its controller bars that ours follow (Edit Mode's Compact, Show Input
-- Prompts, Show Highlight), applied at once; one row per bar, saved per character: its
-- chord, a button pressed to hold a new one (Circle alone: none), then its order; the
-- extra buttons last. Simple Controller: Bars Layout: each bar on (since login) under
-- its own heading with its position sliders, applied at once. Two pages, because no row
-- of Blizzard's list may show or hide by a setting: rows shown by a predicate, even one
-- made of Blizzard's own functions, had moving up or down in the list give "Interface
-- action failed" (2026-11-24; the list's redraw asks the predicate, then marks its rows
-- for the controller through calls Blizzard refuses to addon code), and a controller
-- cannot open a sub-page. The bars are built at login, so a bar's rows carry Blizzard's Apply and
-- UIReload flags, as its graphics settings do: a change waits for Blizzard's Apply
-- button, which reloads the UI. Where each keeps its spells is chosen for it
-- (CB.Layout); a row given a controller page's slots says so once, and in its tooltip.
-- A chord and its order are checked (CB.ChordProblem) before they wait for Apply.
local _, CB = ...

local STEP = 5 -- a slider's step, in the bottom bar's units

-- Every button down now, by Blizzard's name for it.
local function down()
	local state = C_GamePad.GetDeviceMappedState()
	local held = {}
	for index, isDown in pairs(state and state.buttons or {}) do
		-- a Lua array from 1; ButtonIndexToBinding counts from 0
		local name = isDown and C_GamePad.ButtonIndexToBinding(index - 1)
		if name then held[#held + 1] = name end
	end
	return held
end

-- Holding a chord: a frame of ours takes the pad's buttons (none reach the menus),
-- waits for none held (the press that started it), then for buttons held and all let
-- go; the most held at once is the chord, given to `done` in the order they went down.
local capture = CreateFrame("Frame", nil, UIParent)
capture:SetFrameStrata("TOOLTIP")
capture:SetSize(1, 1)
capture:SetPoint("CENTER")
capture:Hide()
capture:SetScript("OnGamePadButtonDown", function() end)
CB.AfterCombat(function()
	capture:EnableGamePadButton(true)
	capture:SetPropagateKeyboardInput(false)
end)
local function hold(done)
	local cleared, most, went = false, {}, {}
	capture:SetScript("OnUpdate", function()
		local held = down()
		if not cleared then
			cleared = #held == 0
			return
		end
		for _, key in ipairs(held) do
			if not tContains(went, key) then went[#went + 1] = key end
		end
		if #held > #most then most = held end
		if #held > 0 or #most == 0 then return end
		capture:SetScript("OnUpdate", nil)
		capture:Hide()
		local keys = {}
		for _, key in ipairs(went) do
			if tContains(most, key) then keys[#keys + 1] = key end
		end
		done(keys)
	end)
	capture:Show()
end

-- A starter bound in Keybindings is refused: the player unbinds it there first, so
-- one button never does two things (P1 casting an extra button's spell as it starts
-- a bar, 2026-11-24).
local function boundStarter(keys)
	for _, key in ipairs(keys) do
		local action = CB.IsStarterKey(key) and GetBindingAction(key)
		if action and action ~= "" then
			return ("%s is bound to %s in Keybindings: unbind it there first."):format(GetBindingText(key), CB.BindingName(action))
		end
	end
end

-- A starter Blizzard's play gives a job of its own (its legend of what each button does,
-- GamepadPersistentInputLegend.lua), not a binding: taken only when held a second time.
local NATIVE = { PADLSTICK = PROMPT_AUTO_RUN, PADRSTICK = PROMPT_PING }
local function nativeJobs(keys)
	local jobs = {}
	for _, key in ipairs(keys) do
		if NATIVE[key] then jobs[#jobs + 1] = NATIVE[key] end
	end
	return table.concat(jobs, " and ")
end

-- A slider's reach: the screen's whole width (or height) either way, in the bottom
-- bar's units (a bar's offset is from its place by Blizzard's bottom bar, CB.Put), so a
-- bar can go anywhere on screen.
local function reach(size, bottom)
	local most = math.ceil(size * UIParent:GetEffectiveScale() / bottom:GetEffectiveScale() / STEP) * STEP
	local options = Settings.CreateSliderOptions(-most, most, STEP)
	options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right)
	return options
end

-- The Layout page: each bar on, its heading and its sliders.
local function layoutPage(db)
	local category, page = Settings.RegisterVerticalLayoutCategory("Simple Controller: Bars Layout")
	local function heading(text) page:AddInitializer(CreateSettingsListSectionHeaderInitializer(text)) end

	-- no controller interface: no bars to move (Bars.lua says so at login)
	local unit = GamepadMainActionBarFrame and GamepadMainActionBarFrame.PageUnit
	local bottom = unit and unit.actionBars.bottomBar
	for _, row in ipairs(CB.Rows()) do
		if CB.Placed(row) and bottom then
			heading(CB.RowName(row))
			for _, axis in ipairs({ { "X", "Left / right", UIParent:GetWidth() }, { "Y", "Down / up", UIParent:GetHeight() } }) do
				local setting = Settings.RegisterAddOnSetting(category, "SCBARS_" .. (row.setting .. axis[1]):upper(),
					row.setting .. axis[1], db, Settings.VarType.Number, axis[2], 0)
				setting:SetValueChangedCallback(CB.Relayout)
				Settings.CreateSlider(category, setting, reach(axis[3], bottom), "Moves this bar from where it starts.")
			end
		end
	end
	Settings.RegisterAddOnCategory(category)
end

-- What a chord's class button (Blizzard's, the chord opens it: Model.lua's `flyout`) is
-- for this character, by Blizzard's own table of them
-- (Blizzard_GamepadActionBars/Camelot: ClassSpellFlyout.lua, PetActionFlyout.lua,
-- PetSpellFlyout.lua); nil where this class has none.
local CLASS_FLYOUTS = {
	DRUID = { LeftClassAction = 262 },
	PALADIN = { LeftClassAction = 270 },
	WARRIOR = { RightClassAction = 269 },
}
local PET_FLYOUTS = { LeftClassAction = "pet commands", RightClassAction = "pet abilities" }
local function overrides(row)
	if not row.flyout then return nil end
	local class = UnitClassBase("player")
	local id = CLASS_FLYOUTS[class] and CLASS_FLYOUTS[class][row.flyout]
	if id then return (GetFlyoutInfo(id)) end
	if class == "HUNTER" or class == "WARLOCK" then return PET_FLYOUTS[row.flyout] end
end

-- Blizzard's own settings of its controller bars, as in Edit Mode, each a checkbox of
-- ours kept to what Blizzard's bars show (CB.EditModeChanged): Show Input Prompts as the
-- player has it, though it may be on under a fade for the bars (CB.Reconcile).
local function blizzardRows(category, db)
	local SETTING = Enum.EditModeGamepadMainActionBarSetting
	local rows = {
		{ key = "blizzardCompact", name = GAMEPAD_TOGGLE_COMPACT_ACTION_BAR, read = CB.Compact, setting = SETTING.Compact,
			tooltip = "Blizzard's Compact, as in Edit Mode: only the bar a chord fires shows." },
		{ key = "blizzardPrompts", name = GAMEPAD_ACTION_BAR_INPUT_PROMPT_TOGGLE, read = CB.ButtonPrompts,
			setting = SETTING.ShowButtonPrompts,
			tooltip = "Blizzard's Show Input Prompts, as in Edit Mode. With a bar on and Compact off they stay on for the bars to hear the triggers, invisible when this is off." },
		{ key = "blizzardHighlight", name = GAMEPAD_ACTION_BAR_HIGHLIGHT_TOGGLE, read = CB.Highlight, setting = SETTING.ShowHighlight,
			tooltip = "Blizzard's Show Highlight, as in Edit Mode: the bar a chord fires is lit, and each chord's buttons light as they are pressed." },
	}
	local settings = {}
	for _, row in ipairs(rows) do
		db[row.key] = row.read()
		local setting = Settings.RegisterAddOnSetting(category, "SCBARS_" .. row.key:upper(), row.key, db,
			Settings.VarType.Boolean, row.name, row.read())
		setting:SetValueChangedCallback(function(_, value)
			if value == row.read() then return end
			local problem
			if row.setting == SETTING.ShowButtonPrompts and CB.NeedsPrompts() then
				-- on for the bars: only the fade changes
				CB.SetPromptsHidden(not value)
				CB.Relayout()
			else
				problem = CB.SetEditMode({ [row.setting] = value })
			end
			if problem then
				CB.Say(problem)
				return setting:SetValue(row.read())
			end
			if row.setting == SETTING.Compact then
				for _, bar in ipairs(CB.Bars()) do
					local untold = bar.keys and bar.order ~= "any" and CB.Untold(bar.keys, CB.ModeWith(value))
					if untold then CB.Say(("%s cannot fire now: %s. Set it to Any order, or Compact off."):format(CB.RowName(bar), untold)) end
				end
			end
		end)
		Settings.CreateCheckbox(category, setting, row.tooltip)
		settings[row] = setting
	end
	CB.OnEditMode(function()
		for _, row in ipairs(rows) do
			if settings[row]:GetValue() ~= row.read() then settings[row]:SetValue(row.read()) end
		end
	end)
end

local ORDER_NAMES = { any = "Any order", only = "Only this order", together = "This order, or pressed together" }

-- Each bar's rows: its chord, pressed to hold a new one (one with no chord is off), and
-- its order.
local function barRows(category, page, db)
	local pending = {} -- [row] = { keys = (false: none), order = } set since login, applied at the reload
	local confirming = {} -- [row] = a chord taking a job of Blizzard's, held once
	local holding -- the row whose chord is being held
	local function current(row)
		local now = pending[row] or {}
		local keys = now.keys
		if keys == nil then keys = row.keys end
		return keys or nil, now.order or row.order
	end
	-- every bar as it will be after Apply, `row` with `keys` and `order`
	local function check(row, keys, order)
		local others, mine = {}, nil
		for _, each in ipairs(CB.Bars()) do
			local eachKeys, eachOrder = current(each)
			local shadow = { name = each.name, keys = eachKeys, order = eachOrder }
			if each == row then shadow.keys, shadow.order, mine = keys, order, shadow end
			others[#others + 1] = shadow
		end
		return CB.ChordProblem(keys, order, mine, others, CB.ModeWith(CB.Compact()))
	end
	-- the dropdown's options, as Blizzard's own dropdowns are given them
	local function orders()
		local container = Settings.CreateControlTextContainer()
		for _, order in ipairs(CB.ORDERS) do container:Add(order, ORDER_NAMES[order]) end
		return container:GetData()
	end
	for _, row in ipairs(CB.Bars()) do
		local chord = Settings.RegisterAddOnSetting(category, "SCBARS_" .. row.setting:upper(), row.setting,
			db, Settings.VarType.String, row.name, "")
		chord:SetCommitFlags(Settings.CommitFlag.Apply, Settings.CommitFlag.UIReload)
		local initializer
		-- the button's words: a string, set again here on each press (never a function)
		local function label(button)
			local text
			if holding == row then
				text = "Hold the buttons, let go"
			elseif confirming[row] then
				text = "Takes " .. confirming[row].jobs .. ": hold again"
			else
				local keys, order = current(row)
				text = keys and CB.ChordName(keys, order) or "Set Chord"
			end
			initializer.data.buttonText = text
			button:SetText(text)
		end
		local function press(button)
			if InCombatLockdown() then return CB.Say("Bars are set out of combat.") end
			holding = row
			label(button)
			hold(function(keys)
				holding = nil
				local _, order = current(row)
				if #keys == 1 and keys[1] == "PAD2" then
					confirming[row], pending[row] = nil, { keys = false, order = order }
					chord:SetValue("")
					return label(button)
				end
				local problem = check(row, keys, order) or boundStarter(keys)
				local text = CB.ChordText(keys)
				if problem then
					confirming[row] = nil
					CB.Say(row.name .. ": " .. problem)
				elseif nativeJobs(keys) ~= "" and not (confirming[row] and confirming[row].text == text) then
					confirming[row] = { text = text, jobs = nativeJobs(keys) }
				else
					confirming[row] = nil
					pending[row] = { keys = keys, order = order }
					chord:SetValue(text)
				end
				label(button)
			end)
		end
		local taken = overrides(row)
		local keys, order = current(row)
		local source = CB.Placed(row)
		initializer = CreateSettingsButtonInitializer(row.name .. (taken and " (overrides " .. taken .. ")" or ""),
			keys and CB.ChordName(keys, order) or "Set Chord", press,
			'Press "Set Chord" then hold the buttons in the order wanted, and let go.' ..
			(source and source.page and ("\nKeeps its spells on %s."):format(source.name) or ""), true)
		page:AddInitializer(initializer)

		local orderSetting = Settings.RegisterAddOnSetting(category, "SCBARS_" .. row.setting:upper() .. "_ORDER",
			row.setting .. "Order", db, Settings.VarType.String, "Order", "any")
		orderSetting:SetCommitFlags(Settings.CommitFlag.Apply, Settings.CommitFlag.UIReload)
		orderSetting:SetValueChangedCallback(function(_, value)
			local now = current(row)
			local problem = now and check(row, now, value)
			if problem then
				CB.Say(row.name .. ": " .. problem)
				return orderSetting:SetValue(select(2, current(row)))
			end
			pending[row] = { keys = (pending[row] or {}).keys, order = value }
		end)
		Settings.CreateDropdown(category, orderSetting, orders,
			"Any order: the chord's buttons pressed in any order.\nOnly this order: in the order the chord was held.\n" ..
			"Pressed together: in that order, or some at once.\nAny other order of its buttons does what Blizzard does with them.")
	end
end

CB.AtLogin(function()
	local db = SimpleControllerBarsDB
	for _, row in ipairs(CB.Paged()) do
		CB.Say(("Simple Controller: %s keeps its spells on %s: no keyboard action bar was free."):format(CB.RowName(row), CB.Placed(row).name))
	end
	local category, page = Settings.RegisterVerticalLayoutCategory("Simple Controller: Bars")
	local function heading(text) page:AddInitializer(CreateSettingsListSectionHeaderInitializer(text)) end
	heading("Blizzard's controller bars")
	blizzardRows(category, db)
	heading("Bars")
	barRows(category, page, db)
	local extras = Settings.RegisterAddOnSetting(category, "SCBARS_EXTRAS", CB.EXTRAS.setting,
		db, Settings.VarType.Boolean, CB.RowName(CB.EXTRAS), Settings.Default.False)
	extras:SetCommitFlags(Settings.CommitFlag.Apply, Settings.CommitFlag.UIReload)
	local tooltip = "Each is bound to a button of your choice in Options > Keybindings > Simple Controller."
	local extrasSource = CB.Placed(CB.EXTRAS)
	if extrasSource and extrasSource.page then tooltip = tooltip .. ("\nKeeps its spells on %s."):format(extrasSource.name) end
	Settings.CreateCheckbox(category, extras, tooltip)
	Settings.RegisterAddOnCategory(category)
	layoutPage(db)
end)
