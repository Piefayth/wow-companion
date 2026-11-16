-- Searching Blizzard's own auction house by exact name, for the controller.
-- The cursor walks Blizzard's results; it fails in any addon's scrolling list
-- (its scroll step calls the list's addon-made functions, which taints it:
-- Auctionator's shopping lists, 2026-11-15). A press runs
--   /click AuctionHouseFrameBuyTab
--   /run WCAHSearch("Name")
--   /click WCAHSearchButton
-- The name goes in with SetText (the box's change handler only calls widget
-- methods); the search is Blizzard's own Search button, clicked through our
-- secure button so it runs untainted.

local button = CreateFrame("Button", "WCAHSearchButton", UIParent, "SecureActionButtonTemplate")
button:SetAttribute("type", "click")
-- /click presses on the up edge, which with useOnKeyDown off is the one that acts
button:SetAttribute("useOnKeyDown", false)
button:RegisterForClicks("AnyDown", "AnyUp")

local watch = CreateFrame("Frame")
watch:RegisterEvent("AUCTION_HOUSE_SHOW")
watch:SetScript("OnEvent", function()
	if InCombatLockdown() or button:GetAttribute("clickbutton") then return end
	button:SetAttribute("clickbutton", AuctionHouseFrame.SearchBar.SearchButton)
end)

function WCAHSearch(name)
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		WC.Say("Open the auction house first.")
		return
	end
	-- quoted: Blizzard's search matches the whole name only
	AuctionHouseFrame.SearchBar.SearchBox:SetText('"' .. name .. '"')
end
