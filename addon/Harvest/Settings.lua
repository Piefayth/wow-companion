-- The addon's page in Blizzard's Options > AddOns: one row, Record (on once
-- installed: installing it is the choice). Off, nothing joins the journal; what is
-- kept stays. Past 20 MB kept the row says so (read at login): with nothing on the
-- PC collecting the journal it only grows, and it never drops anything itself.
local H = Harvest

local LARGE = 20 * 1024 * 1024

H.Events({
	PLAYER_LOGIN = function()
		local kept = H.Kept()
		local name = "Record"
		if kept >= LARGE then name = ("Record (%d MB kept: nothing on the PC is collecting it)"):format(math.floor(kept / 1024 / 1024)) end
		local category = Settings.RegisterVerticalLayoutCategory("Harvest")
		local setting = Settings.RegisterAddOnSetting(category, "HARVEST_ON", "on", HarvestDB,
			Settings.VarType.Boolean, name, Settings.Default.True)
		setting:SetValueChangedCallback(H.Switched)
		Settings.CreateCheckbox(category, setting,
			"Keeps a journal of what your play shows about the game: kills, loot, the creatures you see, the ground you walk, what vendors sell, trainers teach and hand-ins give, as IDs and numbers. No names, no chat, nothing about your character's name, realm or guild.")
		Settings.RegisterAddOnCategory(category)
	end,
})
