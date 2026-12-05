-- TRIAL, removed after it is read (auction plan 8.7): does the house answer a browse sent by addon
-- code (untainted; agent code's went unanswered and wedged the house's messages)? At the house's
-- next opening, out of a fight, 2 s on: one words query, every event timed, more asked while not
-- full; its log in WCBrowseTrialLog, read through the strip.
WCBrowseTrialLog = {}
local log, t0 = WCBrowseTrialLog, 0
local function say(s) log[#log + 1] = ("%.2f %s"):format(GetTime() - t0, s) end
local f = CreateFrame("Frame")
local done, more = false, 0
f:RegisterEvent("AUCTION_HOUSE_SHOW")
f:SetScript("OnEvent", function(_, e, a)
	if e == "AUCTION_HOUSE_SHOW" then
		if done or InCombatLockdown() then return end
		done = true
		C_Timer.After(2, function()
			t0 = GetTime()
			for _, ev in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE",
				"AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
				"AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "AUCTION_HOUSE_SHOW_ERROR" }) do
				f:RegisterEvent(ev)
			end
			say("ready=" .. tostring(C_AuctionHouse.IsThrottledMessageSystemReady()))
			if not C_AuctionHouse.IsThrottledMessageSystemReady() then return say("not sent: not ready") end
			local order = Enum.AuctionHouseSortOrder
			C_AuctionHouse.SendBrowseQuery({ searchString = "linen", sorts = { { sortOrder = order.Price, reverseSort = false },
				{ sortOrder = order.Name, reverseSort = false } }, filters = {}, itemClassFilters = {} })
			say("sent linen")
			C_Timer.After(20, function()
				local all = C_AuctionHouse.GetBrowseResults() or {}
				local r = all[1]
				if r then
					say(("first: id %s lvl %s suffix %s qty %s min %s mine %s"):format(tostring(r.itemKey.itemID), tostring(r.itemKey.itemLevel),
						tostring(r.itemKey.itemSuffix), tostring(r.totalQuantity), tostring(r.minPrice), tostring(r.containsOwnerItem)))
				end
				say(("end: %d rows, full=%s ready=%s"):format(#all, tostring(C_AuctionHouse.HasFullBrowseResults()),
					tostring(C_AuctionHouse.IsThrottledMessageSystemReady())))
				f:UnregisterAllEvents()
			end)
		end)
		return
	end
	local all = C_AuctionHouse.GetBrowseResults() or {}
	say(("%s added=%s all=%d full=%s ready=%s"):format(e:gsub("AUCTION_HOUSE_", ""), type(a) == "table" and #a or tostring(a), #all,
		tostring(C_AuctionHouse.HasFullBrowseResults()), tostring(C_AuctionHouse.IsThrottledMessageSystemReady())))
	if (e == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or e == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
		and not C_AuctionHouse.HasFullBrowseResults() and more < 3 then
		more = more + 1
		C_Timer.After(0.2, function() C_AuctionHouse.RequestMoreBrowseResults() say("asked more " .. more) end)
	end
end)
