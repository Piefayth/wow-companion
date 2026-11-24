-- The addon's page in Blizzard's Options > AddOns: a checkbox per chord, and under it
-- an Advanced page choosing where each keeps its spells. The bars are built at login,
-- so every setting carries Blizzard's Apply and UIReload flags, as its graphics
-- settings do: a change waits for Blizzard's Apply button, which reloads the UI.
local _, CB = ...

local function flagged(setting)
	setting:SetCommitFlags(Settings.CommitFlag.Apply, Settings.CommitFlag.UIReload)
	return setting
end

CB.AtLogin(function()
	local db = SimpleControllerBarsDB
	local placed = CB.Layout(db)
	local category = Settings.RegisterVerticalLayoutCategory("Simple Controller: Bars")
	for _, chord in ipairs(CB.CHORDS) do
		local setting = flagged(Settings.RegisterAddOnSetting(category, "SCBARS_" .. chord.setting:upper(), chord.setting,
			db, Settings.VarType.Boolean, CB.RowName(chord), chord.on and Settings.Default.True or Settings.Default.False))
		local tooltip = ("Replaces %s."):format(chord.replaces)
		if placed[chord] and placed[chord].page then tooltip = tooltip .. "\nUses slots of a controller page." end
		Settings.CreateCheckbox(category, setting, tooltip)
	end

	local advanced = Settings.RegisterVerticalLayoutSubcategory(category, "Advanced")
	for _, row in ipairs(CB.Rows()) do
		local setting = flagged(Settings.RegisterAddOnSetting(advanced, "SCBARS_" .. CB.SlotsKey(row):upper(), CB.SlotsKey(row),
			db, Settings.VarType.String, CB.RowName(row), row.source))
		local function options()
			local container = Settings.CreateControlTextContainer()
			for _, source in ipairs(CB.Choices(db, row)) do
				container:Add(source.id, source.name, source.page and "A controller page: its d-pad paging shows these." or nil)
			end
			return container:GetData()
		end
		Settings.CreateDropdown(advanced, setting, options, "Which of Blizzard's action bars keeps its spells.")
	end
	Settings.RegisterAddOnCategory(category)
end)
