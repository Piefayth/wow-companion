-- How our bags open and close (2026-11-28): Blizzard's own bag path (the pad's bag
-- button, the bag keys, a vendor) opens their combined bags; a protected child of
-- theirs, in its secure OnShow, arms a secure clock (a state driver sets "state-tick"
-- back within 0.2 s), and the set-back shows ours, then hides theirs. So ours is shown
-- after the focus manager has focused theirs (ContainerFrame.OpenBag's FrameShown) and
-- keeps the focus, and theirs, with its footer (the focus button to search, never to
-- gameplay), is gone. All of it is secure: it works in a fight. Their bags opening
-- while ours is shown is the toggle: both close, on the clock's set-back.
-- Unless the character panel is open then (Blizzard opens it with the bags: its
-- character opener, an armor kit's ENCHANT_SPELL_SELECTED): the two are Blizzard's
-- pair, each closing the other as it hides, so theirs stays, unseen, kept with ours:
-- ours takes the focus (shown again), theirs leaves the controller's cycle (the manager's
-- FrameHidden, out of a fight; in one, when it ends), and either hiding hides the other.
-- Circle closes ours (SimpleControllerBagsClose, bound while the cursor is on a slot,
-- Look.lua). Their frame is kept at alpha 0 by an animation of ours for the moment it
-- is open. The same clock gives the focus back after the loot of an item opened from ours.

local B = SimpleControllerBags

function B.Open(f)
	local blizz = ContainerFrameCombinedBags
	if not blizz then return end

	local g = CreateFrame("Frame"):CreateAnimationGroup()
	local a = g:CreateAnimation("Alpha")
	a:SetFromAlpha(1)
	a:SetToAlpha(0)
	a:SetDuration(0.01)
	a:SetTarget(blizz)
	g:SetToFinalAlpha(true)
	g:Play()

	local close = CreateFrame("Button", "SimpleControllerBagsClose", f, "SecureHandlerClickTemplate")
	close:SetAttribute("_onclick", [[ self:GetParent():Hide() ]])
	close:RegisterForClicks("AnyDown")
	local rider = CreateFrame("Frame", "SimpleControllerBagsRider", blizz, "SecureHandlerShowHideTemplate")
	-- the slots' keys go with the window, and theirs if kept with it
	SecureHandlerSetFrameRef(f, "rider", rider)
	SecureHandlerSetFrameRef(f, "theirs", blizz)
	SecureHandlerWrapScript(f, "OnHide", f, [[
		control:ClearBindings()
		local rider = self:GetFrameRef("rider")
		if rider:GetAttribute("kept") then
			rider:SetAttribute("kept", nil)
			self:GetFrameRef("theirs"):Hide()
		end
	]])

	local clock = CreateFrame("Frame", "SimpleControllerBagsClock", UIParent, "SecureHandlerAttributeTemplate")
	function clock:Drop()
		SimpleController.AfterCombat(function()
			local m = GamepadMode and GamepadMode.FrameControlsManager
			if m and rider:GetAttribute("kept") and blizz:IsShown() then m:FrameHidden(blizz) end -- rules: ok out of a fight only (SC.AfterCombat): the suite has no Engine
		end)
	end
	-- the character panel is not protected, so a snippet's handle to it is invalid in a
	-- fight ("Invalid frame handle"); a protected child of it is valid, shown with it
	local panel = CreateFrame("Frame", "SimpleControllerBagsPanelRider", CharacterFrame, "SecureHandlerShowHideTemplate")
	SecureHandlerSetFrameRef(clock, "panel", panel)
	SecureHandlerSetFrameRef(clock, "bags", f)
	SecureHandlerSetFrameRef(clock, "theirs", blizz)
	SecureHandlerSetFrameRef(clock, "rider", rider)
	clock:SetAttribute("_onattributechanged", [[
		if name ~= "state-tick" or value ~= 0 then return end
		local armed = self:GetAttribute("armed")
		if not armed then return end
		self:SetAttribute("armed", nil)
		local bags, theirs, rider = self:GetFrameRef("bags"), self:GetFrameRef("theirs"), self:GetFrameRef("rider")
		-- ours shown again takes the focus; theirs, if kept, stays kept
		local kept = rider:GetAttribute("kept")
		if armed == "refocus" then
			if bags:IsShown() then
				rider:SetAttribute("kept", nil)
				bags:Hide() bags:Show()
				rider:SetAttribute("kept", kept)
			end
			return
		end
		if self:GetFrameRef("panel"):IsVisible() and theirs:IsShown() then
			rider:SetAttribute("kept", nil)
			if bags:IsShown() then bags:Hide() end
			bags:Show()
			rider:SetAttribute("kept", true)
			self:CallMethod("Drop")
			return
		end
		if armed == "shut" then bags:Hide() else bags:Show() end
		theirs:Hide()
	]])
	RegisterStateDriver(clock, "tick", "0")
	SecureHandlerSetFrameRef(rider, "bags", f)
	SecureHandlerSetFrameRef(rider, "clock", clock)
	rider:SetAttribute("_onshow", [[
		local clock = self:GetFrameRef("clock")
		clock:SetAttribute("armed", self:GetFrameRef("bags"):IsShown() and "shut" or "open")
		clock:SetAttribute("state-tick", 1)
	]])
	rider:SetAttribute("_onhide", [[
		if not self:GetAttribute("kept") then return end
		self:SetAttribute("kept", nil)
		self:GetFrameRef("bags"):Hide()
	]])

	-- the loot of an item opened from our bags: Blizzard's loot window hands the pad to
	-- gameplay as it closes whenever the game says the loot is not from an item, which
	-- it says of a clam with autoloot on (measured 2026-11-28). LootReturn.lua marks
	-- such loot ("back"); as the window closes, the clock shows ours again once the
	-- manager is done with theirs, and its secure OnShow takes the focus back.
	local loot = CreateFrame("Frame", "SimpleControllerBagsLootRider", LootFrame, "SecureHandlerShowHideTemplate")
	SecureHandlerSetFrameRef(loot, "clock", clock)
	loot:SetAttribute("_onhide", [[
		if not self:GetAttribute("back") then return end
		self:SetAttribute("back", nil)
		local clock = self:GetFrameRef("clock")
		clock:SetAttribute("armed", "refocus")
		clock:SetAttribute("state-tick", 1)
	]])
end
