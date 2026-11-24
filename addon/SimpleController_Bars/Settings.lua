-- The addon's page in Blizzard's Options > AddOns: a checkbox per chord and one for
-- the extra buttons, all off until switched on, saved per character. The bars are
-- built at login, so each carries Blizzard's Apply and UIReload flags, as its
-- graphics settings do: a change waits for Blizzard's Apply button, which reloads
-- the UI. Where each keeps its spells is chosen for it
-- (CB.Layout); a row given a controller page's slots says so once.
local _, CB = ...

CB.AtLogin(function()
	local db = SimpleControllerBarsDB
	local placed, paged = CB.Layout(db, CB.IsEmpty)
	for _, row in ipairs(paged) do
		CB.Say(("Simple Controller: %s keeps its spells on %s: no keyboard action bar was free."):format(CB.RowName(row), placed[row].name))
	end
	local category = Settings.RegisterVerticalLayoutCategory("Simple Controller: Bars")
	for _, row in ipairs(CB.Rows()) do
		local setting = Settings.RegisterAddOnSetting(category, "SCBARS_" .. row.setting:upper(), row.setting,
			db, Settings.VarType.Boolean, CB.RowName(row), Settings.Default.False)
		setting:SetCommitFlags(Settings.CommitFlag.Apply, Settings.CommitFlag.UIReload)
		local tooltip = row.replaces and ("Replaces %s."):format(row.replaces)
			or "Eight buttons you bind to any key in Keybindings > Simple Controller."
		if placed[row] and placed[row].page then
			tooltip = tooltip .. ("\nKeeps its spells on %s."):format(placed[row].name)
		end
		Settings.CreateCheckbox(category, setting, tooltip)
	end
	Settings.RegisterAddOnCategory(category)
end)
