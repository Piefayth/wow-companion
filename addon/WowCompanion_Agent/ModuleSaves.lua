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
local asked = {} -- name -> the table handed out before the save was read
local ready = false

local function fill(db, defaults)
	for k, v in pairs(defaults or {}) do
		if db[k] == nil then db[k] = type(v) == "table" and CopyTable(v) or v end
	end
	return db
end

function WC.Settings(name, defaults)
	if not ready then
		asked[name] = asked[name] or {}
		return fill(asked[name], defaults)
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
			local n = type(db) == "table" and WC.SaveConstants(db) or 1
			if not most or n > most then biggest, most = name, n end
		end
		if not biggest then return end
		WowCompanionModulesDB[biggest] = nil
		WC.Problem(("Module %s's saved data was dropped at logout: %d values, more than a save file can hold with the rest"):format(biggest, most))
	end
end
WC.Saved("WowCompanion_Agent", "WowCompanionModulesDB", shrink)

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, addon)
	if addon ~= "WowCompanion_Agent" then return end
	self:UnregisterEvent("ADDON_LOADED")
	-- once: what Core's save held for the modules (WowCompanionDB.mods) moved here; Core's
	-- problems and Market's chart are taken by their own owners (until docs/PLAN.md's removal)
	local old = WowCompanionDB and WowCompanionDB.mods
	if old then
		for name, db in pairs(old) do
			if name ~= "Problems" and name ~= "PriceChart" then
				if WowCompanionModulesDB[name] == nil then WowCompanionModulesDB[name] = db end
				old[name] = nil
			end
		end
		if next(old) == nil then WowCompanionDB.mods = nil end
	end
	for name, db in pairs(asked) do
		for k, v in pairs(WowCompanionModulesDB[name] or {}) do db[k] = v end
		WowCompanionModulesDB[name] = db
	end
	asked = nil
	ready = true
end)
