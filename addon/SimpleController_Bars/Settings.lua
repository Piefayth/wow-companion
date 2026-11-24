-- The addon's page in Blizzard's Options > AddOns: a checkbox per chord, saved per
-- character. The bars are built at login, so each carries Blizzard's Apply and
-- UIReload flags, as its graphics settings do: a change waits for Blizzard's Apply
-- button, which reloads the UI. Where each keeps its spells is chosen for it
-- (CB.Layout); a row given a controller page's slots says so once.
local _, CB = ...

CB.AtLogin(function()
	local db = SimpleControllerBarsDB
	local placed, paged = CB.Layout(db, CB.IsEmpty)
	for _, row in ipairs(paged) do
		CB.Say(("Simple Controller: %s keeps its spells on %s: no keyboard action bar was free."):format(CB.RowName(row), placed[row].name))
	end
	local category = Settings.RegisterVerticalLayoutCategory("Simple Controller: Bars")
	for _, chord in ipairs(CB.CHORDS) do
		local setting = Settings.RegisterAddOnSetting(category, "SCBARS_" .. chord.setting:upper(), chord.setting,
			db, Settings.VarType.Boolean, CB.RowName(chord), chord.on and Settings.Default.True or Settings.Default.False)
		setting:SetCommitFlags(Settings.CommitFlag.Apply, Settings.CommitFlag.UIReload)
		local tooltip = ("Replaces %s."):format(chord.replaces)
		if placed[chord] and placed[chord].page then
			tooltip = tooltip .. ("\nKeeps its spells on %s."):format(placed[chord].name)
		end
		Settings.CreateCheckbox(category, setting, tooltip)
	end
	Settings.RegisterAddOnCategory(category)
end)
