-- How our bags open and close (2026-11-28): Blizzard's own bag path (the pad's bag
-- button, the bag keys, a vendor) opens their combined bags; a protected child of
-- theirs, in its secure OnShow, arms a secure clock (a state driver sets "state-tick"
-- back within 0.2 s), and the set-back shows ours, then hides theirs. So ours is shown
-- after the focus manager has focused theirs (ContainerFrame.OpenBag's FrameShown) and
-- keeps the focus, and theirs, with its footer (the focus button to search, never to
-- gameplay), is gone. All of it is secure: it works in a fight. Their bags opening
-- while ours is shown is the toggle: both close, on the clock's set-back; unless a
-- spell targeting an item opened them (held, below), or a window that opens them with it
-- (a vendor: it keeps the focus, below).
-- Unless the character panel is open then (Blizzard opens it with the bags: its
-- character opener, an armor kit's ENCHANT_SPELL_SELECTED): the two are Blizzard's
-- pair, each closing the other as it hides, so theirs stays, unseen, kept with ours:
-- ours takes the focus (shown again), theirs leaves the controller's cycle (the manager's
-- FrameHidden, out of a fight; in one, when it ends), and either hiding hides the other;
-- but the kit's targeting ending closes theirs (it was not open before it), which
-- leaves ours open (held, below), as Blizzard's bags stay open when they were.
-- Circle closes ours (SimpleControllerBagsClose, bound while the cursor is on a slot,
-- Look.lua). Their frame is kept at alpha 0 by an animation of ours for the moment it
-- is open. The same clock gives the focus back after the loot of an item opened from ours.

local B = SimpleControllerBags
local lootRider

function B.MarkLootReturn(on)
	if lootRider and not InCombatLockdown() then lootRider:SetAttribute("back", on or nil) end
end

function B.Open(f)
	local blizz = ContainerFrameCombinedBags
	if not blizz then return end

	local fade = {}
	for key, to in pairs({ unseen = 0, seen = 1 }) do
		local g = CreateFrame("Frame"):CreateAnimationGroup()
		local a = g:CreateAnimation("Alpha")
		a:SetFromAlpha(to)
		a:SetToAlpha(to)
		a:SetDuration(0.01)
		a:SetTarget(blizz)
		g:SetToFinalAlpha(true)
		fade[key] = g
	end
	local function blizzSeen(on)
		fade[on and "unseen" or "seen"]:Stop()
		fade[on and "seen" or "unseen"]:Play()
	end
	local function padActive()
		return InputUtil and InputUtil.IsGamepadUIEnabled() and true or false
	end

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
		rider:GetFrameRef("clock"):SetAttribute("armed", nil)
		rider:SetAttribute("by", nil)
		if rider:GetAttribute("held") then
			rider:SetAttribute("held", nil)
			self:GetFrameRef("theirs"):Hide()
		end
		if rider:GetAttribute("kept") then
			rider:SetAttribute("kept", nil)
			self:GetFrameRef("theirs"):Hide()
		end
	]])

	local clock = CreateFrame("Frame", "SimpleControllerBagsClock", UIParent, "SecureHandlerAttributeTemplate")
	function clock:Drop()
		SimpleController.AfterCombat(function()
			local m = GamepadMode and GamepadMode.FrameControlsManager
			if m and rider:GetAttribute("kept") and blizz:IsShown() then m:FrameHidden(blizz) end -- rules: ok(engine-only) out of a fight only (SC.AfterCombat): the suite has no Engine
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
		-- held is set aside while ours is shown again: it would hide theirs as ours
		-- hides, and theirs hiding closes the character panel (an armor kit's)
		if self:GetFrameRef("panel"):IsVisible() and theirs:IsShown() then
			local held = rider:GetAttribute("held")
			rider:SetAttribute("held", nil)
			rider:SetAttribute("kept", nil)
			if bags:IsShown() then bags:Hide() end
			bags:Show()
			rider:SetAttribute("kept", true)
			rider:SetAttribute("held", held)
			self:CallMethod("Drop")
			return
		end
		if rider:GetAttribute("held") then return end
		if armed == "with" then theirs:Hide() return end
		if armed == "shut" then bags:Hide() else bags:Show() end
		theirs:Hide()
	]])
	RegisterStateDriver(clock, "tick", "0")
	SecureHandlerSetFrameRef(rider, "bags", f)
	SecureHandlerSetFrameRef(rider, "clock", clock)
	local function syncMode()
		local on = padActive()
		clock:SetAttribute("armed", nil)
		rider:SetAttribute("padMode", on)
		blizzSeen(not on)
		if not on and f:IsShown() then f:Hide() end
	end
	syncMode()
	local mode = CreateFrame("Frame")
	mode:RegisterEvent("INPUT_DEVICE_INTERFACE_TRANSITION")
	mode:SetScript("OnEvent", function() SimpleController.AfterCombat(syncMode) end)
	rider:SetAttribute("_onshow", [[
		if not self:GetAttribute("padMode") then return end
		local clock = self:GetFrameRef("clock")
		local bags = self:GetFrameRef("bags")
		for i = 1, self:GetAttribute("openers") or 0 do
			if self:GetFrameRef("opener" .. i):IsVisible() then
				if not bags:IsShown() then
					self:SetAttribute("by", i)
					bags:Show()
				end
				clock:SetAttribute("armed", "with")
				clock:SetAttribute("state-tick", 1)
				return
			end
		end
		clock:SetAttribute("armed", self:GetFrameRef("bags"):IsShown() and "shut" or "open")
		clock:SetAttribute("state-tick", 1)
	]])
	rider:SetAttribute("_onhide", [[
		self:GetFrameRef("clock"):SetAttribute("armed", nil)
		if self:GetAttribute("held") then
			self:SetAttribute("held", nil)
			self:SetAttribute("kept", nil)
			return
		end
		if not self:GetAttribute("kept") then return end
		self:SetAttribute("kept", nil)
		self:GetFrameRef("bags"):Hide()
	]])

	-- A window that opens the bags with it (a vendor, the mailbox, the bank, a trade, the
	-- auction house) keeps the focus, as with Blizzard's bags: ours is shown at once,
	-- before the manager focuses theirs and then that window, never on the clock; it
	-- closes with that window if it opened ours. A protected child of each window says
	-- it is open (a snippet's handle to theirs is invalid in a fight).
	local openers = 0
	local function opener(frame)
		if not frame or InCombatLockdown() then return end
		openers = openers + 1
		local r = CreateFrame("Frame", nil, frame, "SecureHandlerShowHideTemplate")
		r:SetAttribute("i", openers)
		SecureHandlerSetFrameRef(r, "rider", rider)
		SecureHandlerSetFrameRef(r, "bags", f)
		r:SetAttribute("_onhide", [[
			local rider = self:GetFrameRef("rider")
			if rider:GetAttribute("by") ~= self:GetAttribute("i") then return end
			rider:SetAttribute("by", nil)
			self:GetFrameRef("bags"):Hide()
		]])
		SecureHandlerSetFrameRef(rider, "opener" .. openers, r)
		rider:SetAttribute("openers", openers)
	end
	local OPENERS = { MerchantFrame = true, MailFrame = true, BankFrame = true, TradeFrame = true,
		AuctionHouseFrame = true, ItemInteractionFrame = true, ScrappingMachineFrame = true }
	local function find()
		for name in pairs(OPENERS) do
			if _G[name] and not InCombatLockdown() then OPENERS[name] = nil opener(_G[name]) end
		end
	end
	find()
	local loaded = CreateFrame("Frame") -- the load-on-demand ones, as they load
	loaded:RegisterEvent("ADDON_LOADED")
	loaded:SetScript("OnEvent", function() if next(OPENERS) then SimpleController.AfterCombat(find) end end)

	-- A spell that targets an item opens theirs (ContainerFrame.lua's
	-- CURRENT_SPELL_CAST_CHANGED: a Waylaid Crate's Stock Crate), as often as the event
	-- comes, and closes them when it ends: never the toggle. Theirs is held open, unseen,
	-- so a repeat opens nothing; it leaves the controller's cycle (the manager's wrapped
	-- FrameHidden), which focuses ours again on the slot the cursor was on, and its
	-- closing leaves ours open. Held past the targeting, they are the pair again (kept).
	-- Out of a fight only (a protected frame's attributes); in one it toggles.
	rider:HookScript("OnShow", function()
		if InCombatLockdown() or not rider:GetAttribute("padMode") or not (f:IsShown() and SpellCanTargetItem()) then return end
		rider:SetAttribute("held", true)
		C_Timer.After(0, function()
			local m = GamepadMode and GamepadMode.FrameControlsManager
			if InCombatLockdown() or not (m and blizz:IsShown() and f:IsShown()) then return end
			local slot = f.focused
			if slot and SmartNavigation then SmartNavigation:SetTargetButtonForFrame(f, slot) end -- rules: ok(engine-only) out of a fight
			m:FrameHidden(blizz) -- rules: ok(engine-only) out of a fight
			if slot and SmartNavigation then SmartNavigation:SetTargetButtonForFrame(f, nil) end -- rules: ok(engine-only) out of a fight
		end)
	end)
	clock:RegisterEvent("CURRENT_SPELL_CAST_CHANGED")
	clock:SetScript("OnEvent", function()
		if SpellCanTargetItem() then return end
		C_Timer.After(0, function()
			if InCombatLockdown() or not rider:GetAttribute("held") then return end
			rider:SetAttribute("held", nil)
			if blizz:IsShown() then rider:SetAttribute("kept", true) end
		end)
	end)

	-- the loot of an item opened from our bags: Blizzard's loot window hands the pad to
	-- gameplay as it closes whenever the game says the loot is not from an item, which
	-- it says of a clam with autoloot on (measured 2026-11-28). LootReturn.lua marks
	-- such loot ("back"); as the window closes, the clock shows ours again once the
	-- manager is done with theirs, and its secure OnShow takes the focus back.
	lootRider = CreateFrame("Frame", "SimpleControllerBagsLootRider", LootFrame, "SecureHandlerShowHideTemplate")
	SecureHandlerSetFrameRef(lootRider, "clock", clock)
	lootRider:SetAttribute("_onhide", [[
		if not self:GetAttribute("back") then return end
		self:SetAttribute("back", nil)
		local clock = self:GetFrameRef("clock")
		if not clock:GetFrameRef("rider"):GetAttribute("padMode") then return end
		clock:SetAttribute("armed", "refocus")
		clock:SetAttribute("state-tick", 1)
	]])
end
