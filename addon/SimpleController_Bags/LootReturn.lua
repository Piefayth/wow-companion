-- Focus back to the bags after the loot of an item opened from them (a clam).
--
-- Loot that begins while the bags have the controller's focus (LOOT_READY comes before
-- the loot window shows and takes it) is theirs: two things can then lose the focus.
--
-- Blizzard's loot window hands the pad to gameplay as it closes whenever the game says
-- the loot is not from an item (LOOT_OPENED's own word), which it says of a clam with
-- autoloot on (measured 2026-11-28). So the loot rider (Open.lua) is marked then, and
-- as the window closes it shows the bags again, securely, which takes the focus back.
-- A protected frame cannot be marked in a fight: there, the focus still goes.
--
-- And the window hides each slot as it is looted and closes a moment later. A cross
-- press in that gap lands on the empty space where the slot was: a mouse-down on no
-- region, which the focus manager answers by handing the pad to the player
-- (FrameControlsManager:OnGlobalRegionMouseDown; the focus log, 2026-11-25). A
-- mouse-enabled frame of ours behind the window gives that press a region: the manager
-- finds no window of its own above it and leaves the focus alone.
--
-- Nothing of Blizzard's is touched: the manager's focus is only read.

local B = SimpleControllerBags

local cover = CreateFrame("Frame", nil, UIParent)
cover:EnableMouse(true)
cover:Hide()

local ours -- the loot that began in the bags
cover:RegisterEvent("LOOT_READY")
cover:RegisterEvent("LOOT_OPENED")
cover:SetScript("OnEvent", function(_, event, _, fromItem)
	if event == "LOOT_READY" then
		local m = GamepadMode and GamepadMode.FrameControlsManager
		ours = B.frame ~= nil and m ~= nil and m.isUIFocused and m.focusedFrame == B.frame
		return
	end
	local rider = SimpleControllerBagsLootRider
	if rider and not InCombatLockdown() then rider:SetAttribute("back", (ours and not fromItem) or nil) end
	if not ours or not LootFrame:IsShown() then return end
	cover:SetAllPoints(LootFrame)
	cover:SetFrameStrata(LootFrame:GetFrameStrata())
	cover:SetFrameLevel(LootFrame:GetFrameLevel())
	cover:Show()
end)
cover:SetScript("OnUpdate", function()
	if not LootFrame:IsShown() then cover:Hide() end
end)
