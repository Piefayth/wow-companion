-- The addon's page in Blizzard's Options > AddOns. The bars are built at login, so
-- a change applies at the next reload.
local _, CB = ...

local function slots(chord)
	local where = chord.first < 181 and "keyboard action bars 6-8, which the controller never shows"
		or "Blizzard's controller action page 2"
	return ("slots %d-%d (%s)"):format(chord.first, chord.first + 7, where)
end

CB.AtLogin(function()
	local category, layout = Settings.RegisterVerticalLayoutCategory("Chord Bars")
	for _, chord in ipairs(CB.CHORDS) do
		local held = CB.KeysText(chord.keys)
		local setting = Settings.RegisterAddOnSetting(category, "CHORDBARS_" .. chord.setting:upper(), chord.setting,
			ChordBarsDB, Settings.VarType.Boolean, held, chord.on and Settings.Default.True or Settings.Default.False)
		Settings.CreateCheckbox(category, setting, ("Eight more buttons: hold %s, in any order, and press a d-pad or face button.\n\nWithout Chord Bars, %s with a button %s.\n\nIts spells are kept in %s. Applies at the next reload.")
			:format(held, held, chord.without, slots(chord)))
	end
	layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Extra buttons",
		"Eight more buttons for any key, L3 and paddles too: bind them in Options > Keybindings > Chord Bars. A bound one shows under your bottom bar. To fill one, open the controller's bind screen, pick a spell, and press the extra button's key."))
	Settings.RegisterAddOnCategory(category)
end)
