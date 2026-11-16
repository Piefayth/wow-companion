-- Searching Blizzard's own auction house by exact name, for the controller.
-- A press runs
--   /click AuctionHouseFrameBuyTab
--   /run WCAHSearch("Name")
-- which only fills the search box, and the player presses Blizzard's Search
-- button with the cursor. The box is filled a frame later: the tab's click has
-- just shown the results list, and any measuring before the frame is drawn
-- (SetText lays the box out) runs the list's OnSizeChanged, and so its layout,
-- under our code (Blizzard's own warning, ScrollBox.lua); its fields were found
-- tainted by WowCompanion_Agent and the cursor failed in it (2026-11-15).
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
	C_Timer.After(0, function()
		AuctionHouseFrame.SearchBar.SearchBox:SetText('"' .. name .. '"')
	end)
end
