-- At an auctioneer the Companion's Counter tab is the auction house (the player, 2026-12-05: "when I
-- go to the auction house I just want to open up the Companion's auction stuff and do everything
-- there"; player/research/auction-replacement-plan-2026-12-05.md, its section 7 the trials).
--
-- Blizzard's window stays shown for the visit, unseen, and the Companion window stands in for it
-- (StandIn.lua: the mechanics, each measured live here on 2026-12-05). At each opening ours shows the
-- Counter, whatever place the last visit left the tab in; closing ours closes the house
-- (C_AuctionHouse.CloseAuctionHouse). A buy, a post and a cancel through the tab's secure button
-- with theirs unseen were each sent and answered once, nothing refused, no taint (2026-12-05). In a
-- fight Blizzard's window shows (the player: rare, and Blizzard's window showing then is fine).
-- A bag item used at the house goes to Sell (below): their unseen Sell tab never keeps it.
if not WC.StandIn then return end

local stand = WC.StandIn({
	frame = function() return AuctionHouseFrame end,
	open = function() return WC.Market.Open() end,
	close = function() C_AuctionHouse.CloseAuctionHouse() end,
	show = function()
		-- the Counter at its home, whatever place the last visit left the tab in, the cursor where a
		-- fresh page puts it (the first door that does something: Scan when it can, else Sell); then the
		-- tab (a place linked from another tab goes back to that tab as it is popped)
		local tool = WC.AuctionBuying.tool
		if tool then
			tool:Home()
			-- a fresh page's pick: no row chosen, no place in the list remembered
			tool.chosen = nil
			tool.list:Reset()
		end
		WC.Companion.ShowTab("Counter")
	end,
})

-- A bag item used at the house (square in our bags, a right click): Blizzard's click code hands it
-- to their Sell tab (ContainerFrame.lua), whose slot locks it (C_Item.LockItem) until the slot is
-- emptied or the house closes. Unseen, the item only went grey (the player, 2026-12-05). So while
-- ours stands in, what their slot was just handed is unlocked again by the game's own call, and
-- Sell opens with the cursor on that item's row and takes the controller. Their slot is read
-- (its GetItem), never set;
-- each hand-over is a location of theirs made for it, answered once.
local answered = setmetatable({}, { __mode = "k" })
local function handed()
	local theirs = AuctionHouseFrame
	if not (stand.Standing() and theirs) then return end
	for _, name in ipairs({ "ItemSellFrame", "CommoditiesSellFrame" }) do
		local form = theirs[name]
		local loc = form and form:GetItem()
		if loc and not answered[loc] and loc:IsValid() then
			answered[loc] = true
			C_Item.UnlockItem(loc)
			local link, price = C_Item.GetItemLink(loc), WC.Use("price")
			local key = link and price and price.kind(link)
			if key and WC.Companion.Open then
				WC.Companion.Open("selling", key)
				-- and the controller goes with it, from the bags to our window (the player, 2026-12-05:
				-- "I would expect the Companion to take focus"): the manager's FrameShown, out of a fight
				WC.ReturnFocus(WC.Companion.window())
			end
		end
	end
end

local events = CreateFrame("Frame")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("ITEM_LOCK_CHANGED")
events:SetScript("OnEvent", function(_, event)
	if event == "ITEM_LOCK_CHANGED" then
		-- a frame on: their slot holds the item by then
		if stand.Standing() then C_Timer.After(0, handed) end
	elseif event == "AUCTION_HOUSE_SHOW" then
		stand.Opened()
	else
		stand.Closed()
	end
end)
