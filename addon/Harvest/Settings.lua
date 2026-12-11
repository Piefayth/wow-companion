-- The addon's page in Blizzard's Options > AddOns: four rows.
-- Record (on once installed: installing it is the choice). Off, nothing joins the
-- journal; what is kept stays. Past 20 MB kept the row says so (read at login): with
-- nothing on the PC collecting the journal it only grows, and it never drops anything.
-- Write the combat log (on once installed, as Record; the player, 2026-12-02): on, each
-- login and reload turns the game's combat log file on, as /combatlog does, for a reader on the PC
-- (tools/combatlog.py). If Options > Network > Advanced Combat Logging is off at login while
-- ticked, the row says so without changing the CVar. Unticked, logging is left as it is: the
-- player's own /combatlog is never turned off.
-- Harvest mode and its hidden plates (off until the player ticks them): Mode.lua.
local H = Harvest

local LARGE = 20 * 1024 * 1024

H.Events("Settings", {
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

		local logName = "Write the combat log"
		if HarvestDB.combatLog ~= false and C_CVar and C_CVar.GetCVar and C_CVar.GetCVar("advancedCombatLogging") ~= "1" then
			logName = "Write the combat log (Options > Network > Advanced Combat Logging is off: needed for creature positions and health)"
		end
		local log = Settings.RegisterAddOnSetting(category, "HARVEST_COMBAT_LOG", "combatLog", HarvestDB,
			Settings.VarType.Boolean, logName, Settings.Default.True)
		log:SetValueChangedCallback(function(_, on) if on then LoggingCombat(true) end end)
		Settings.CreateCheckbox(category, log,
			"Turns on the game's combat log file (the Logs folder) at every login, as /combatlog does, so the PC can read each creature's position, health and the spells it casts. Options > Network > Advanced Combat Logging adds each unit's position and health to the file. Unticked, the log is left as it is.")
		if HarvestDB.combatLog ~= false then LoggingCombat(true) end

		local mode = Settings.RegisterAddOnSetting(category, "HARVEST_MODE", "mode", HarvestDB,
			Settings.VarType.Boolean, "Harvest mode", Settings.Default.False)
		mode:SetValueChangedCallback(H.ModeApply)
		Settings.CreateCheckbox(category, mode,
			"Turns on every nameplate setting a walk needs for the Compendium's map to count the ground seen whole: friendly NPCs', enemies' and minor creatures' plates, plates out of a fight, plates for creatures off the screen, and plates reaching 45 yards. Your own settings are kept and put back when it is turned off, and at every logout (it sets them again at login). A setting you change yourself while it is on stays as you set it. In a fight the change waits for its end.")

		local hidden = Settings.RegisterAddOnSetting(category, "HARVEST_MODE_HIDDEN", "modeHidden", HarvestDB,
			Settings.VarType.Boolean, "Harvest mode: hide the plates", Settings.Default.False)
		hidden:SetValueChangedCallback(H.ModeApply)
		Settings.CreateCheckbox(category, hidden,
			"While Harvest mode is on, draws every nameplate fully transparent (your target's too): they still exist, so Harvest still records each creature, but none shows. Your own transparency settings are kept and put back as above. Does nothing while Harvest mode is off.")
		Settings.RegisterAddOnCategory(category)
	end,
})
