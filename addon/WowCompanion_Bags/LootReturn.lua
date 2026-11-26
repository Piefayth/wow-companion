-- Focus back to the bags after a clam or other container's loot window.
--
-- Blizzard's loot window hides each slot as it is looted and closes a moment
-- later. A cross press in that gap lands on the empty space where the slot was:
-- a mouse-down on no region, which the focus manager answers by handing the pad
-- to the player (FrameControlsManager:OnGlobalRegionMouseDown), so the loot
-- window then closes with nothing focused instead of returning to the bags
-- (the focus log, 2026-11-25). A mouse-enabled frame of ours behind the window
-- gives that press a region: the manager finds no window of its own above it
-- and leaves the focus alone. Nothing of Blizzard's is touched; the frame
-- follows the window by our own events and a look at whether it is shown.

local cover = CreateFrame("Frame", nil, UIParent)
cover:EnableMouse(true)
cover:Hide()

cover:RegisterEvent("LOOT_OPENED")
cover:SetScript("OnEvent", function(_, _, _, fromItem)
	if not fromItem or not LootFrame:IsShown() then return end
	cover:SetAllPoints(LootFrame)
	cover:SetFrameStrata(LootFrame:GetFrameStrata())
	cover:SetFrameLevel(LootFrame:GetFrameLevel())
	cover:Show()
end)
cover:SetScript("OnUpdate", function()
	if not LootFrame:IsShown() then cover:Hide() end
end)
