-- At an auctioneer the Companion's Auction tab is the auction house (the player, 2026-12-05: "when I
-- go to the auction house I just want to open up the Companion's auction stuff and do everything
-- there"; player/research/auction-replacement-plan-2026-12-05.md, its section 7 the trials).
--
-- Blizzard's window cannot be closed or kept from opening: its OnHide closes the house, and the
-- game's API answers only while the house is open. So it opens as it always does and stays shown
-- for the visit, unseen, and ours stands in for it (the bags' "kept" case, Simple Controller: Bags'
-- Open.lua). Each step was measured live on 2026-12-05, the player's hands on the pad:
--   - ours shown a frame after theirs takes the controller's focus and keeps it;
--   - theirs unseen by an alpha animation of ours aimed at it (their alpha is no Lua state of
--     theirs); the alpha stays through a close and a reopen, so each opening says which it is;
--   - theirs out of the controller's cycle by the manager's own wrapped FrameHidden
--     (WC.OutOfCycle), asked at every opening: their show puts it back;
--   - ours where theirs is, by two attributes of our own panel: beside their double-wide frame the
--     panel manager lays ours in its right slot, past their width, and when ours does not fit
--     there it closes theirs, and so the house. An xoffset of minus their width and the manager's
--     spacing puts ours on their corner; a width of 1 always fits;
--   - a buy, a post and a cancel through the tab's secure button with theirs unseen: each sent
--     and answered once, nothing refused, no taint.
-- Ours is at least their size there (the window's AtLeast) and on their corner, so it lies over
-- their whole rectangle and takes every click a mouse would give their unseen frame.
-- Closing ours closes the house by the game's own call; Blizzard's handler then hides its frame.
-- The house closing (walking away) closes ours when the house opened it. In a fight nothing of
-- ours is asked: Blizzard's window shows, and ours stands in when the fight ends if the house is
-- still open (the player: rare, and Blizzard's window showing then is fine).
-- A bag item used at the house goes to Selling (below): their unseen Sell tab never keeps it.
-- With the agents off there is no Companion window: none of this runs.
if not (WC.Companion and WC.Companion.window and WC.Companion.ShowTab) then return end

local standing = false -- ours stands in for theirs now
local opened = false   -- the house opened our window (so the house closing closes it)
local hooked = false
local asked = false    -- the house was asked to close (ours closed) and has not answered yet

-- their frame seen or unseen: two animations of ours aimed at it, each ending on its alpha
local fade
local function seen(on)
	if not fade then
		fade = {}
		for key, to in pairs({ unseen = 0, seen = 1 }) do
			local group = CreateFrame("Frame"):CreateAnimationGroup()
			local a = group:CreateAnimation("Alpha")
			a:SetFromAlpha(1 - to)
			a:SetToAlpha(to)
			a:SetDuration(0.01)
			a:SetTarget(AuctionHouseFrame)
			group:SetToFinalAlpha(true)
			fade[key] = group
		end
	end
	fade[on and "unseen" or "seen"]:Stop()
	fade[on and "seen" or "unseen"]:Play()
end

-- our panel beside theirs: on their corner and always fitting; nil, as it stands alone
local function place(theirs)
	local w = WC.Companion.window()
	if theirs then
		local width = theirs:GetWidth() * theirs:GetScale()
		SetUIPanelAttribute(w, "xoffset", -(width + (GetUIPanelLayoutAttribute("PANEl_SPACING_X") or 0)))
		SetUIPanelAttribute(w, "width", 1)
		w.AtLeast(width, theirs:GetHeight() * theirs:GetScale())
	else
		SetUIPanelAttribute(w, "xoffset", nil)
		SetUIPanelAttribute(w, "width", nil)
		w.AtLeast()
	end
end

local function standIn()
	local theirs = AuctionHouseFrame
	if standing or not (theirs and theirs:IsShown() and WC.Market.Open()) then return end
	local w = WC.Companion.window()
	if not hooked then
		hooked = true
		-- ours closing closes the house: the game's own call, and Blizzard hides its frame itself
		w:HookScript("OnHide", function()
			if not standing or asked then return end
			asked = true
			C_AuctionHouse.CloseAuctionHouse()
		end)
	end
	opened = not WC.PanelShown(w)
	place(theirs)
	-- the Counter, whatever place the last visit left the tab in; then the tab (a place linked from
	-- another tab goes back to that tab as it is popped)
	local tool = WC.AuctionBuying.tool
	if tool then tool:Home() end
	WC.Companion.ShowTab("Auction")
	-- open already: laid again, beside theirs
	if not opened then w:Hide() end
	WC.ShowPanel(w)
	standing = true
	seen(false)
	WC.OutOfCycle(theirs)
end

-- A bag item used at the house (square in our bags, a right click): Blizzard's click code hands it
-- to their Sell tab (ContainerFrame.lua), whose slot locks it (C_Item.LockItem) until the slot is
-- emptied or the house closes. Unseen, the item only went grey (the player, 2026-12-05). So while
-- ours stands in, what their slot was just handed is unlocked again by the game's own call, and
-- Selling opens with the cursor on that item's row and takes the controller. Their slot is read
-- (its GetItem), never set;
-- each hand-over is a location of theirs made for it, answered once.
local answered = setmetatable({}, { __mode = "k" })
local function handed()
	local theirs = AuctionHouseFrame
	if not (standing and theirs) then return end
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
		if standing then C_Timer.After(0, handed) end
		return
	end
	if event == "AUCTION_HOUSE_SHOW" then
		-- a frame on: Blizzard has shown and focused theirs by then, whichever heard the event first
		C_Timer.After(0, function()
			if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return end
			if InCombatLockdown() then seen(true) end
			WC.AfterCombat(standIn)
		end)
		return
	end
	local was, byHouse = standing, opened
	standing, opened, asked = false, false, false
	if not was then return end
	WC.AfterCombat(function()
		place(nil)
		if byHouse then WC.HidePanel(WC.Companion.window()) end
	end)
end)
