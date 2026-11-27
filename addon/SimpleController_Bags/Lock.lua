-- Locked items (WC.BagsLock): single items the player never wants sold, by
-- the item's own GUID (one copy, never every copy of its kind), kept in
-- WowCompanionBagsDB.locked through reloads. R3 on an item in the bags locks or
-- unlocks it (the legend's Lock): bound to our button only while the cursor is
-- on a bag item, out of a fight (R3 is Ping otherwise). No entry in the item's
-- triangle menu: any entry of ours fails the controller there
-- (docs/api-useful.md). A locked item is never put in Sell or Auction, so
-- nothing of ours offers it; while a vendor is open the game's own item lock
-- (C_Item.LockItem, measured holding 2026-11-27) is on each one, as Blizzard
-- does to an item in the auction sell slot, and taken off when the vendor closes.

local L = {}
WC.BagsLock = L

local function store()
	WowCompanionBagsDB.locked = WowCompanionBagsDB.locked or {}
	return WowCompanionBagsDB.locked
end

local function guid(bag, slot)
	local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
	return loc:IsValid() and C_Item.GetItemGUID(loc) or nil
end

function L.At(bag, slot)
	local g = WowCompanionBagsDB and WowCompanionBagsDB.locked and guid(bag, slot)
	return g and WowCompanionBagsDB.locked[g] or false
end

-- the slots the game lock is on now, so closing the vendor frees exactly those
local held = {}
local atVendor = false

local function each(fn)
	for bag = BACKPACK_CONTAINER, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do fn(bag, slot) end
	end
end

local function release()
	for key, loc in pairs(held) do
		if loc:IsValid() then C_Item.UnlockItem(loc) end
		held[key] = nil
	end
end

-- the game lock on exactly the slots holding a locked item (they move: sorting,
-- a swap, a stack split)
local function hold()
	release()
	each(function(bag, slot)
		if L.At(bag, slot) then
			local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
			C_Item.LockItem(loc)
			held[bag * 100 + slot] = loc
		end
	end)
end

-- the locked items in the bags now, GUID -> item ID, to notice one gone at a vendor
local function present()
	local n = {}
	each(function(bag, slot) if L.At(bag, slot) then n[guid(bag, slot)] = C_Container.GetContainerItemID(bag, slot) end end)
	return n
end
local before = {}

function L.Toggle(bag, slot)
	local g, id = guid(bag, slot), C_Container.GetContainerItemID(bag, slot)
	if not g then return end
	local name = C_Item.GetItemNameByID(id) or ("item " .. id)
	store()[g] = not L.At(bag, slot) or nil
	WC.Say(L.At(bag, slot) and ("Locked this " .. name .. ": it will not be sold.") or ("Unlocked this " .. name .. "."))
	if atVendor then hold() before = present() end
	if WCBags and WCBags:IsShown() then WCBags:Paint() end
	if L.Legend then L.Legend() end
end

local f = CreateFrame("Frame")
f:RegisterEvent("MERCHANT_SHOW")
f:RegisterEvent("MERCHANT_CLOSED")
f:RegisterEvent("BAG_UPDATE_DELAYED")
f:SetScript("OnEvent", function(_, event)
	if event == "MERCHANT_SHOW" then
		atVendor = true
		hold()
		before = present()
	elseif event == "MERCHANT_CLOSED" then
		atVendor = false
		release()
	elseif atVendor then
		-- a locked item gone from the bags while its kind is newest on the
		-- vendor's Buyback tab was sold past the lock: say so while it can be
		-- bought back
		local now = present()
		local last = GetBuybackItemLink(GetNumBuybackItems())
		local sold = last and C_Item.GetItemInfoInstant(last)
		for g, id in pairs(before) do
			if not now[g] and id == sold then
				WC.Say(("%s was sold although locked: buy it back on the Buyback tab.")
					:format(C_Item.GetItemNameByID(id) or ("item " .. id)))
			end
		end
		before = now
		hold()
	end
end)

-- R3 while the cursor is on an item in the bags
local key = CreateFrame("Button", "WCBagsLockKey", UIParent)
local at
key:SetScript("OnClick", function()
	if at then L.Toggle(at[1], at[2]) end
end)
local bound = false
local function bind(on)
	if on == bound or InCombatLockdown() then return end
	bound = on
	if on then SetOverrideBindingClick(key, true, "PADRSTICK", "WCBagsLockKey")
	else ClearOverrideBindings(key) end
end
local function legend()
	local pr = WCBags and WCBags.lockPrompt
	if not (pr and pr.SetPromptText) then return end
	pcall(pr.SetPromptText, pr, at and L.At(at[1], at[2]) and "Unlock" or "Lock")
	pr:SetAlpha(bound and 1 or 0.4)
end
L.Legend = legend
local function follow(_, _, bag, slot)
	at = bag and { bag, slot } or nil
	bind(at ~= nil and C_Container.GetContainerItemID(bag, slot) ~= nil)
	legend()
end
local hooked = CreateFrame("Frame")
hooked:RegisterEvent("PLAYER_LOGIN")
hooked:RegisterEvent("PLAYER_REGEN_DISABLED")
hooked:RegisterEvent("PLAYER_REGEN_ENABLED")
hooked:SetScript("OnEvent", function(_, event)
	-- the bags are built at load, or when a fight at load ends
	if WCBags and not hooked.done then
		hooked.done = true
		hooksecurefunc(WCBags, "Mark", follow)
		WCBags:HookScript("OnHide", function() at = nil bind(false) end)
	end
	if event == "PLAYER_LOGIN" then return
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- R3 is Ping again in a fight (still allowed as the fight begins)
		ClearOverrideBindings(key) bound = false legend()
	elseif WCBags and WCBags:IsShown() and at then
		bind(C_Container.GetContainerItemID(at[1], at[2]) ~= nil) legend()
	end
end)
