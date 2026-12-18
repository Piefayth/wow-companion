		EARLY = WC.Settings("Kept", { a = 1, c = 4 })
		WowCompanionModulesDB = { Kept = { a = 2, b = 3 } }
		WowCompanionAgentDB = { conv = "hello" }
		FIRE("ADDON_LOADED", "WowCompanion_Agent")
		LOGOUT_ORDER = {}
		local packer = CreateFrame()
		packer:RegisterEvent("PLAYER_LOGOUT")
		packer:SetScript("OnEvent", function()
			LOGOUT_ORDER[#LOGOUT_ORDER + 1] = "packer"
			local packed = {}
			for i = 1, WC.SAVE_SAFE + 10 do packed[i] = 2000000 + i end
			WowCompanionModulesDB.LatePacker = { packed = packed }
		end)
		-- wrap guardFrame's OnEvent to record when it runs relative to packer
		local guardFrame = FRAMES[1]
		local guardOnEvent = guardFrame.scripts.OnEvent
		guardFrame:SetScript("OnEvent", function(self, event, ...)
			if event == "PLAYER_LOGOUT" then LOGOUT_ORDER[#LOGOUT_ORDER + 1] = "guard" end
			return guardOnEvent(self, event, ...)
		end)
		local big = {}
		for i = 1, WC.SAVE_SAFE + 10 do big[i] = 1000000 + i end
		WowCompanionModulesDB.Hoarder = { queue = big }
		FIRE("PLAYER_ENTERING_WORLD")
		FIRE("PLAYER_LOGOUT")
