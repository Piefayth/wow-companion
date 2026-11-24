-- The addon's page in Blizzard's Options > AddOns. The bars are built at login, so
-- each setting carries Blizzard's UIReload flag: its tooltip says so, and closing
-- Options after a change reloads the UI, as Blizzard's own such settings do.
local _, CB = ...

local function slots(chord)
	local where = chord.first < 181 and "keyboard action bars 6-8, which the controller never shows"
		or "Blizzard's controller action page 2"
	return ("slots %d-%d (%s)"):format(chord.first, chord.first + 7, where)
end

CB.AtLogin(function()
	local category = Settings.RegisterVerticalLayoutCategory("Simple Controller: Bars")
	for _, chord in ipairs(CB.CHORDS) do
		local held = CB.KeysText(chord.keys)
		local setting = Settings.RegisterAddOnSetting(category, "CHORDBARS_" .. chord.setting:upper(), chord.setting,
			SimpleControllerBarsDB, Settings.VarType.Boolean, held, chord.on and Settings.Default.True or Settings.Default.False)
		setting:SetCommitFlags(Settings.CommitFlag.UIReload)
		Settings.CreateCheckbox(category, setting, ("Eight more buttons: hold %s, in any order, and press a d-pad or face button.\n\nWithout it, %s with a button %s.\n\nIts spells are kept in %s.")
			:format(held, held, chord.without, slots(chord)))
	end
	Settings.RegisterAddOnCategory(category)
end)
