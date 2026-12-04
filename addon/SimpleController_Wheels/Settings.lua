-- The wheels' page in Options > AddOns: this character's wheels by name, each
-- Four-way or Eight-way, applied at once (new wheels are four-way: an eight-way
-- wheel's diagonals are hard to hit with a stick), and paged or not (Wheel.lua). A
-- wheel unpaged keeps the slots past its one page, hidden, back when set eight-way
-- or paged again. Above them, for every wheel: its button pressed again while open,
-- and whether a paged wheel opens on the page it closed on. The wheels are listed as they
-- are at login: one made later shows after a reload.
local _, SW = ...

local function ways()
	local options = Settings.CreateControlTextContainer()
	options:Add(4, "Four-way")
	options:Add(8, "Eight-way")
	return options:GetData()
end

function SW.Settings()
	local category, page = Settings.RegisterVerticalLayoutCategory("Simple Controller: Wheels")
	local wheels = SimpleControllerWheelsDB.wheels
	local keys = {}
	for key in pairs(wheels) do keys[#keys + 1] = key end
	table.sort(keys, function(a, b) return (wheels[a].label or a) < (wheels[b].label or b) end)
	-- a wheel's button pressed again while it is open
	local AGAIN = { nothing = "Nothing", last = "Cast Previous", close = "Cancel" }
	local function setAgain(value)
		SimpleControllerWheelsDB.again = value
		SW.AfterCombat(function() WCWheelRing:SetAttribute("wc-again", value) end)
	end
	setAgain(SimpleControllerWheelsDB.again or "last")
	local again = Settings.RegisterProxySetting(category, "SCWHEELS_AGAIN", Settings.VarType.String,
		"Press a wheel's button again", "last",
		function() return SimpleControllerWheelsDB.again or "last" end, setAgain)
	Settings.CreateDropdown(category, again, function()
		local options = Settings.CreateControlTextContainer()
		for _, value in ipairs({ "nothing", "last", "close" }) do options:Add(value, AGAIN[value]) end
		return options:GetData()
	end, "While a wheel is open, its button again: Nothing (it stays open), Cast Previous (what it used last), or Cancel (it closes).")
	local function setRemember(value)
		SimpleControllerWheelsDB.forgetPage = not value or nil
		SW.AfterCombat(function() WCWheelRing:SetAttribute("wc-forget-page", not value) end)
	end
	setRemember(not SimpleControllerWheelsDB.forgetPage)
	local remember = Settings.RegisterProxySetting(category, "SCWHEELS_REMEMBER_PAGE", Settings.VarType.Boolean,
		"Paged wheels open where you left them", true,
		function() return not SimpleControllerWheelsDB.forgetPage end, setRemember)
	Settings.CreateCheckbox(category, remember, "On: a paged wheel opens on the page it closed on. Off: it always opens on its first page.")
	-- Trial (2026-12-04): how a wheel with names shows them (Ring.lua's LOOKS), for every
	-- wheel that has no look of its own. Goes when one is picked.
	local LOOKS = { { "blizzard", "As now (Blizzard's places)" }, { "crown", "1 Crown: name by the icon" },
		{ "engraved", "2 Engraved: small capitals" }, { "hub", "3 Hub: the name in the middle" },
		{ "hubcap", "4 Hub and small capitals" }, { "lit", "5 Only the one aimed at" },
		{ "under", "6 Large under the wheel" } }
	SimpleControllerRing.look = SimpleControllerWheelsDB.nameLook or "blizzard"
	local nameLook = Settings.RegisterProxySetting(category, "SCWHEELS_NAME_LOOK", Settings.VarType.String,
		"Slot names (trial)", "blizzard",
		function() return SimpleControllerWheelsDB.nameLook or "blizzard" end,
		function(value)
			SimpleControllerWheelsDB.nameLook = value
			SimpleControllerRing.look = value
		end)
	Settings.CreateDropdown(category, nameLook, function()
		local options = Settings.CreateControlTextContainer()
		for _, each in ipairs(LOOKS) do options:Add(each[1], each[2]) end
		return options:GetData()
	end, "How a wheel that shows its slots' names writes them. Open a wheel after choosing: it takes the look at once.")
	if #keys == 0 then
		page:AddInitializer(CreateSettingsListSectionHeaderInitializer("No wheels yet: Add Wheel in Edit Action Bars."))
	end

	for _, key in ipairs(keys) do
		-- its name, then what is on it: a wheel's macro icon follows what it used last
		local name = wheels[key].label or key
		for _, icon in ipairs(SW.Icons(key)) do name = name .. " |T" .. icon .. ":18|t" end
		local setting = Settings.RegisterProxySetting(category, "SCWHEELS_" .. key:upper(), Settings.VarType.Number,
			name, 4,
			function() return wheels[key] and wheels[key].four and 4 or 8 end,
			function(value)
				if not wheels[key] then return end
				wheels[key].four = value == 4 or nil
				SW.AfterCombat(function() WCWheel.Rebuild(true) end)
			end)
		Settings.CreateDropdown(category, setting, ways, "Four-way: up, right, down, left. Eight-way adds the diagonals.")
		local paged = Settings.RegisterProxySetting(category, "SCWHEELS_" .. key:upper() .. "_PAGED", Settings.VarType.Boolean,
			(wheels[key].label or key) .. ": pages", false,
			function() return wheels[key] and wheels[key].paged or false end,
			function(value)
				if not wheels[key] then return end
				wheels[key].paged = value or nil
				SW.AfterCombat(function() WCWheel.Rebuild(true) end)
			end)
		Settings.CreateCheckbox(category, paged, "Its slots run on past one wheel, a page at a time; L1 and R1 flip pages while it is open, so they do nothing else then. Off: one wheel, and the shoulders stay yours.")
	end
	Settings.RegisterAddOnCategory(category)
end
