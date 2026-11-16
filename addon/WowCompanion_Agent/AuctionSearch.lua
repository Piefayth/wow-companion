-- Searching Blizzard's own auction house by exact name, for the controller.
-- A press runs
--   /click AuctionHouseFrameBuyTab
--   /run WCAHSearch("Name")
-- which only fills the search box (SetText; the box's change handler writes no
-- Lua state), and the player presses Blizzard's Search button with the cursor.
-- The search itself must start from their press: run from our code (a secure
-- button's "clickbutton" set by us, 2026-11-15) Blizzard's SendBrowseQuery ran
-- tainted, wrote its results list tainted, and the cursor failed on every move
-- in it until a reload.

function WCAHSearch(name)
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		WC.Say("Open the auction house first.")
		return
	end
	-- quoted: Blizzard's search matches the whole name only
	AuctionHouseFrame.SearchBar.SearchBox:SetText('"' .. name .. '"')
end
