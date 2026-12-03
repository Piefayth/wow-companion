-- The addon's page in Blizzard's Options > AddOns: two rows.
-- Record (on once installed: installing it is the choice). Off, nothing joins the
-- journal; what is kept stays. Past 20 MB kept the row says so (read at login): with
-- nothing on the PC collecting the journal it only grows, and it never drops anything.
-- Write the combat log (on once installed, as Record; the player, 2026-12-02): on, each
-- login and reload turns the game's combat log file on, as /combatlog does, for a reader on the PC
-- (tools/combatlog.py). Unticked, logging is left as it is: the player's own
-- /combatlog is never turned off.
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
			"Keeps a journal of what your play shows about the game: kills, loot, the creatures you see, the ground you walk, what vendors sell, trainers teach and hand-ins give, your quests, level and standings, as IDs and numbers. No names, no chat, nothing about your character's name, realm or guild.")

		local log = Settings.RegisterAddOnSetting(category, "HARVEST_COMBAT_LOG", "combatLog", HarvestDB,
			Settings.VarType.Boolean, "Write the combat log", Settings.Default.True)
		log:SetValueChangedCallback(function(_, on) if on then LoggingCombat(true) end end)
		Settings.CreateCheckbox(category, log,
			"Turns on the game's combat log file (the Logs folder) at every login, as /combatlog does, so the PC can read each creature's health and the spells it casts. Options > Network > Advanced Combat Logging adds each unit's health to the file. Unticked, the log is left as it is.")
		if HarvestDB.combatLog ~= false then LoggingCombat(true) end
		Settings.RegisterAddOnCategory(category)
	end,
})
