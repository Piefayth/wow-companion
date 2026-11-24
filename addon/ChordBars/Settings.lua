-- The addon's page in Blizzard's Options > AddOns. The bars are built at login, so
-- a change applies at the next reload.
local _, CB = ...

local SIDES = {
	{ key = "left", name = "Left chord bar (L1 + L2)",
		tooltip = "Eight more buttons, cast with L1 and L2 held together (in either order) and a d-pad or face button. They use slots 213-220, Blizzard's action page 2. Replaces what L1 + L2 opens: your class's flyout (a Druid's forms, a Paladin's auras) or your pet's commands. Applies at the next reload." },
	{ key = "right", name = "Right chord bar (R1 + R2)",
		tooltip = "Eight more buttons, cast with R1 and R2 held together (in either order) and a d-pad or face button. They use slots 221-228, Blizzard's action page 2. Replaces what R1 + R2 opens: your class's flyout (a Warrior's stances) or your pet's spells. Applies at the next reload." },
}

CB.AtLogin(function()
	local category, layout = Settings.RegisterVerticalLayoutCategory("Chord Bars")
	for _, side in ipairs(SIDES) do
		local setting = Settings.RegisterAddOnSetting(category, "CHORDBARS_" .. side.key:upper(), side.key, ChordBarsDB,
			Settings.VarType.Boolean, side.name, Settings.Default.True)
		Settings.CreateCheckbox(category, setting, side.tooltip)
	end
	layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Extra buttons",
		"Eight more buttons for any key, L3 and paddles too: bind them in Options > Keybindings > Chord Bars. A bound one shows under your bottom bar. To fill one, open the controller's bind screen, pick a spell, and press the extra button's key."))
	Settings.RegisterAddOnCategory(category)
end)
