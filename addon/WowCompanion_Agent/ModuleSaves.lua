-- The agents' modules' saved tables: WC.Settings(name, defaults) is module name's table in
-- WowCompanionModulesDB, defaults filled in without overwriting. Modules run in this addon
-- (Modules.lua), so their data lives in its save, never in Core's: a module that saves too
-- much can only cost its own data (a module's 2 MB queue in Core's save made the game load
-- none of Core's settings, 2026-12-04). Core's guard (Engine.lua, WC.Saved) counts this
-- addon's save at every logout; past what a save file can hold, the largest modules' data
-- is dropped, each said by WC.Problem, until it fits, never the conversations'.
--
-- A module may ask for its table as its file runs, before this addon's saved variables are
-- read (its ADDON_LOADED): the table it got is kept, and what was saved is put into it then.
local K = WC.Kept("Agent/ModuleSaves") -- kept across this file's second run (Startup.lua's WC.Kept)
K.asked = K.asked or {} -- name -> the table handed out before the save was read
K.ready = K.ready or false

local function fill(db, defaults)
	for k, v in pairs(defaults or {}) do
		if db[k] == nil then db[k] = type(v) == "table" and CopyTable(v) or v end
	end
	return db
end

function WC.Settings(name, defaults)
	if not K.ready then
		K.asked[name] = K.asked[name] or {}
		return fill(K.asked[name], defaults)
	end
	local db = WowCompanionModulesDB[name] or {}
	WowCompanionModulesDB[name] = db
	return fill(db, defaults)
end

-- the largest module's data dropped, until the save fits (Core's guard asks)
local function shrink()
	while WC.SaveConstants("WowCompanionAgentDB", "WowCompanionModulesDB") > WC.SAVE_SAFE do
		local biggest, most
		for name, db in pairs(WowCompanionModulesDB) do
			if type(db) == "table" then
				local n = WC.SaveConstants(db)
				if not most or n > most then biggest, most = name, n end
			end
		end
		if not biggest then return end
		WowCompanionModulesDB[biggest] = nil
		WC.Problem(("Module %s's saved data was dropped at logout: %d values, more than a save file can hold with the rest"):format(biggest, most))
	end
end
WC.Saved("WowCompanion_Agent", "WowCompanionModulesDB", shrink)

if not K.loader then
	K.loader = CreateFrame("Frame")
	K.loader:RegisterEvent("ADDON_LOADED")
end
K.loader:SetScript("OnEvent", function(self, _, addon)
	if addon ~= "WowCompanion_Agent" then return end
	self:UnregisterEvent("ADDON_LOADED")
	-- once: what Core's save held for the modules (via WC.LegacyMods) copied here, marked
	-- _moved; the old copy is cleared (WC.ClearLegacyMod) only when this save has come back
	-- from disk with the mark (whether a /reload reads a SavedVariables entry new to the .toc
	-- is unmeasured: if not, the copy is made again and nothing is lost). Core's Problems is
	-- left to Board.lua and the old price chart's settings are discarded by Core.
	local old = WC.LegacyMods and WC.LegacyMods()
	if old then
		local back = WowCompanionModulesDB._moved
		for name, db in pairs(old) do
			if back then
				WC.ClearLegacyMod(name)
			elseif WowCompanionModulesDB[name] == nil then
				WowCompanionModulesDB[name] = db
			end
		end
		WowCompanionModulesDB._moved = true
	end
	for name, db in pairs(K.asked) do
		for k, v in pairs(WowCompanionModulesDB[name] or {}) do db[k] = v end
		WowCompanionModulesDB[name] = db
	end
	K.asked = nil
	K.ready = true
end)
